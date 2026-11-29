import AppKit
import ApplicationServices
import AVFoundation
import Observation
import OSLog
import Speech

/// Voice control: hold the hotkey and speak, release and Pocket does it.
/// Owns the push-to-talk hotkey (registered only while switched on), the
/// capsule by the cursor, the Esc / Return grab and the OpenRouter key.
/// One command at a time; Esc stops it at any point.
/// See docs/plan-voice-control.md.
@MainActor
@Observable
final class VoiceControlService {
    enum Phase: Equatable {
        case idle
        /// Hotkey held, microphone on.
        case listening
        /// Released: the transcript is finishing or the command runs.
        case running
    }

    enum PermissionStatus: Equatable {
        case granted
        /// macOS has not asked yet: asking shows the system dialog.
        case notAsked
        /// Refused before: only System Settings can change it.
        case denied
    }

    private(set) var phase: Phase = .idle
    /// An OpenRouter key is in the Keychain. Read on first need — every
    /// Keychain read may prompt, so not at launch.
    private(set) var keySaved = false
    private(set) var microphone: PermissionStatus = .notAsked
    private(set) var speechRecognition: PermissionStatus = .notAsked
    private(set) var accessibility = false

    var speechReady: Bool { microphone == .granted && speechRecognition == .granted }

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let speech: SpeechCaptureService
    @ObservationIgnored private let hotkeys: HotkeyService
    @ObservationIgnored private let vault = SecretVault(service: "com.dk2la.pocket.voice")
    @ObservationIgnored private let keyGrab = VoiceKeyGrab()
    @ObservationIgnored private var capsuleController: VoiceCapsuleController?
    @ObservationIgnored private var reader: AccessibilityScreenReader?
    @ObservationIgnored private var performer: VoiceActionPerformer?
    @ObservationIgnored private var keyLoaded = false
    @ObservationIgnored private var startTask: Task<Void, Never>?
    @ObservationIgnored private var runTask: Task<Void, Never>?
    /// Bumped on every press. A continuation of an earlier command (its
    /// microphone start, stop or run) checks it and steps aside, so a quick
    /// re-press never has its new session stopped or ended by the old one.
    @ObservationIgnored private var session = 0
    /// Released, the transcript still finishing: no step has run yet.
    @ObservationIgnored private var pendingRunnerStart = false
    @ObservationIgnored private var pendingConfirmation: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private let log = Logger(subsystem: "com.dk2la.pocket", category: "voice")

    private static let keyAccount = "openrouter"
    /// A reason it cannot start, held long enough to read.
    private static let noticeHold: Duration = .seconds(4)

    init(settings: AppSettings, speech: SpeechCaptureService, hotkeys: HotkeyService) {
        self.settings = settings
        self.speech = speech
        self.hotkeys = hotkeys
        keyGrab.onEscape = { [weak self] in self?.cancel() }
        keyGrab.onReturn = { [weak self] in self?.resolveConfirmation(true) }
    }

    // MARK: - Switch and hotkey

    /// Registers the push-to-talk hotkey while voice control is on, takes
    /// it away (stopping a command) once it is off. Safe to call on every
    /// settings change.
    func syncHotkey() {
        let enabled = settings.voiceControlEnabled
        let registered = hotkeys.isRegistered(.voiceControl)
        if enabled, !registered {
            hotkeys.register(
                .voiceControl,
                onPress: { [weak self] in self?.hotkeyPressed() },
                onRelease: { [weak self] in self?.hotkeyReleased() }
            )
        } else if !enabled, registered {
            hotkeys.unregister(.voiceControl)
            cancel()
        }
    }

    /// The Settings switch. Turning it on asks for whatever access is
    /// still missing.
    func setEnabled(_ on: Bool) {
        let wasOn = settings.voiceControlEnabled
        settings.voiceControlEnabled = on
        syncHotkey()
        if on, !wasOn {
            screenReader.warmInstalledApps()
            Task { await requestMissingAccess() }
        }
    }

    // MARK: - Key

    func loadKeyState() {
        guard !keyLoaded else { return }
        keyLoaded = true
        keySaved = vault.secret(account: Self.keyAccount) != nil
    }

    /// False when the Keychain refused it.
    @discardableResult
    func saveKey(_ raw: String) -> Bool {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return false }
        do {
            try vault.set(key, account: Self.keyAccount)
            keyLoaded = true
            keySaved = true
            log.info("openrouter key saved")
            return true
        } catch {
            log.error("openrouter key not saved: \(error, privacy: .public)")
            return false
        }
    }

    func removeKey() {
        vault.delete(account: Self.keyAccount)
        keyLoaded = true
        keySaved = false
        log.info("openrouter key removed")
    }

    // MARK: - Access

    func refreshPermissions() {
        microphone = switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .granted
        case .notDetermined: .notAsked
        default: .denied
        }
        speechRecognition = switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: .granted
        case .notDetermined: .notAsked
        default: .denied
        }
        accessibility = AXIsProcessTrusted()
    }

    /// Microphone and speech recognition through the system dialogs (the
    /// panel steps aside for them), then Accessibility through System
    /// Settings with the drag hint.
    func requestMissingAccess() async {
        refreshPermissions()
        if !speechReady {
            await requestSpeechAccess()
        }
        if !accessibility {
            requestAccessibility()
        }
    }

    /// The dialogs when macOS has not asked yet; the privacy pane when it
    /// was refused before.
    func requestSpeechAccess() async {
        refreshPermissions()
        if SpeechCaptureService.permissionsUnanswered {
            _ = await PanelHold.shared.yielding { await SpeechCaptureService.requestPermissions() }
            refreshPermissions()
        } else if microphone == .denied {
            NSWorkspace.shared.openPrivacyPane("Microphone")
        } else if speechRecognition == .denied {
            NSWorkspace.shared.openPrivacyPane("SpeechRecognition")
        }
    }

    func requestAccessibility() {
        PermissionGuide.shared.show(.accessibility) { [weak self] in
            self?.refreshPermissions()
        }
    }

    // MARK: - A command

    private var capsule: VoiceCapsuleController {
        if let capsuleController { return capsuleController }
        let made = VoiceCapsuleController(settings: settings, speech: speech)
        capsuleController = made
        return made
    }

    private var screenReader: AccessibilityScreenReader {
        if let reader { return reader }
        let made = AccessibilityScreenReader()
        reader = made
        return made
    }

    private func hotkeyPressed() {
        // One command at a time: a press while one runs is ignored.
        guard phase == .idle else { return }
        // The installed-app list is ready by the time the phrase is.
        screenReader.warmInstalledApps()
        refreshPermissions()
        loadKeyState()
        let readiness = VoiceReadiness(
            hasKey: keySaved,
            speechGranted: speechReady,
            accessibilityGranted: accessibility,
            dictationBusy: speech.phase != .idle && speech.phase != .denied
        )
        if let blocker = readiness.blocker {
            log.info("voice blocked: \(String(describing: blocker), privacy: .public)")
            capsule.finish(.notice(message(for: blocker)), hold: Self.noticeHold)
            if blocker.opensSettings {
                requestSettings(page: .voice)
            }
            return
        }
        session += 1
        let token = session
        phase = .listening
        keyGrab.grabEscape()
        capsule.show(.listening)
        let locale = settings.voiceSpeechLocale
        startTask = Task { [weak self] in
            guard let self else { return }
            await self.speech.start(locale: locale)
            guard self.session == token, self.phase == .listening, self.speech.phase != .recording else { return }
            // Refused or no input device: nothing to listen with.
            self.end(.notice(L10n.t(self.speech.phase == .denied ? .voiceNeedsSpeech : .voiceMicFailed)))
        }
    }

    private func hotkeyReleased() {
        guard phase == .listening else { return }
        phase = .running
        pendingRunnerStart = true
        capsule.show(.working(L10n.t(.voiceThinking)))
        let starting = startTask
        let token = session
        runTask = Task { [weak self] in
            await starting?.value
            // A newer press means this session's microphone is long gone.
            guard let self, self.session == token else { return }
            let transcript = await self.speech.stop()
            guard !Task.isCancelled, self.session == token, self.phase == .running else { return }
            guard let phrase = VoicePhrase.command(from: transcript) else {
                self.end(.notice(L10n.t(.voiceNotHeard)))
                return
            }
            guard let key = self.vault.secret(account: Self.keyAccount) else {
                self.end(.notice(L10n.t(.voiceNeedsKey)))
                return
            }
            self.log.info("voice command chars=\(phrase.count, privacy: .public)")
            let runner = self.makeRunner(apiKey: key)
            let outcome = await runner.run(phrase: phrase) { [weak self] event in
                guard self?.session == token else { return }
                self?.show(event)
            }
            guard self.session == token else { return }
            #if DEBUG
            self.log.notice("voice outcome: \(outcome.summaryLine, privacy: .public)")
            #else
            self.log.notice("voice outcome: \(outcome.summaryLine, privacy: .private)")
            #endif
            self.end(.finished(outcome.summaryLine, Self.mood(of: outcome)))
        }
    }

    /// Esc, or voice control switched off: stops listening or the command.
    func cancel() {
        switch phase {
        case .idle:
            return
        case .listening:
            // The microphone may still be coming up: stop it once it is.
            let starting = startTask
            let token = session
            Task { [weak self] in
                await starting?.value
                // Pressed again meanwhile: the microphone is the new session's.
                guard let self, self.session == token else { return }
                _ = await self.speech.stop()
            }
            end(.finished(L10n.t(.voiceStopped), .stopped))
        case .running:
            resolveConfirmation(false)
            // Still finishing the transcript: nothing ran yet. Otherwise
            // the runner sees the cancellation and reports what it did.
            if let runTask, pendingRunnerStart {
                runTask.cancel()
                end(.finished(L10n.t(.voiceStopped), .stopped))
            } else {
                runTask?.cancel()
            }
        }
    }

    private func makeRunner(apiKey: String) -> VoiceCommandRunner {
        let reader = screenReader
        let performer = performer ?? VoiceActionPerformer(reader: reader)
        self.performer = performer
        pendingRunnerStart = false
        let runner = VoiceCommandRunner(
            screen: reader,
            hands: PassingEscape(hands: performer, keyGrab: keyGrab),
            decider: JevClient(apiKey: apiKey),
            confirmer: self
        )
        runner.trace = { [log] index, plan, answers in
            Self.trace(log: log, index: index, plan: plan, answers: answers)
        }
        return runner
    }

    /// One line per decision, to see why a command went where it went. The
    /// picks quote the screen and the command, so release builds keep
    /// them private in the log.
    private static func trace(log: Logger, index: Int, plan: VoiceStepPlan, answers: [String: DecisionAnswer]) {
        func describe(_ question: String) -> String {
            guard let answer = answers[question] else { return "\(question)=none" }
            let text = plan.questions[question]?.options.first { $0.key == answer.choice }?.description ?? "?"
            return "\(question)=\(text) (\(String(format: "%.2f", answer.confidence)))"
        }
        let options = plan.questions[VoiceOptions.stepQuestion]?.options.count ?? 0
        let picks = [VoiceOptions.stepQuestion, VoiceOptions.textQuestion, VoiceOptions.partQuestion]
            .filter { plan.questions[$0] != nil }
            .map(describe)
            .joined(separator: " | ")
        #if DEBUG
        log.notice("voice step \(index, privacy: .public) options=\(options, privacy: .public) \(picks, privacy: .public)")
        #else
        log.notice("voice step \(index, privacy: .public) options=\(options, privacy: .public) \(picks, privacy: .private)")
        #endif
    }

    private func show(_ event: VoiceRunEvent) {
        guard phase == .running else { return }
        switch event {
        case .thinking:
            capsule.show(.working(L10n.t(.voiceThinking)))
        case .performing(let step):
            capsule.show(.working(step))
        case .confirming:
            // `confirm(_:risk:)` right after shows the question.
            break
        }
    }

    private func end(_ state: VoiceCapsuleState) {
        phase = .idle
        resolveConfirmation(false)
        keyGrab.releaseAll()
        startTask = nil
        runTask = nil
        pendingRunnerStart = false
        switch state {
        case .notice: capsule.finish(state, hold: Self.noticeHold)
        case .finished(_, .problem): capsule.finish(state, hold: VoiceCapsuleController.problemHold)
        default: capsule.finish(state)
        }
    }

    private func resolveConfirmation(_ answer: Bool) {
        guard let pending = pendingConfirmation else { return }
        pendingConfirmation = nil
        pending.resume(returning: answer)
    }

    private func message(for blocker: VoiceBlocker) -> String {
        switch blocker {
        case .dictationBusy: L10n.t(.voiceBusy)
        case .noKey: L10n.t(.voiceNeedsKey)
        case .speechAccess: L10n.t(.voiceNeedsSpeech)
        case .accessibility: L10n.t(.voiceNeedsAX)
        }
    }

    private static func mood(of outcome: VoiceRunOutcome) -> VoiceCapsuleState.Mood {
        switch outcome {
        case .done: .done
        case .cancelled: .stopped
        case .stuck, .stepLimit, .failed: .problem
        }
    }
}

// MARK: - ⏎ / Esc

extension VoiceControlService: StepConfirming {
    /// Shows the question in the capsule and takes Return for the answer;
    /// Esc (or the command being stopped) is a no.
    func confirm(_ prompt: String, risk: RiskKind) async -> Bool {
        guard phase == .running, !Task.isCancelled else { return false }
        resolveConfirmation(false)
        capsule.show(.confirming(prompt))
        keyGrab.grabReturn()
        let answer = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                pendingConfirmation = continuation
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.resolveConfirmation(false) }
        }
        keyGrab.releaseReturn()
        if phase == .running {
            capsule.show(.working(L10n.t(.voiceThinking)))
        }
        log.info("voice confirmation \(answer ? "yes" : "no", privacy: .public)")
        return answer
    }
}

/// Lets an Esc step through Pocket's own Esc grab, so pressing Escape as a
/// step closes the app's popover instead of cancelling the command.
@MainActor
private struct PassingEscape: ActionPerforming {
    let hands: ActionPerforming
    let keyGrab: VoiceKeyGrab

    func perform(_ action: VoiceAction) async -> Bool {
        guard action == .key(.escape) else { return await hands.perform(action) }
        return await keyGrab.passingEscape { await hands.perform(action) }
    }
}
