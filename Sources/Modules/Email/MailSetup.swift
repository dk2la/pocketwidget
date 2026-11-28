import AppKit
import Observation

/// What a mail setup form holds while the user fills it: the provider, the
/// address, the password and — for a custom provider — its servers. Shared
/// by the setup in the Mail module and the one in Settings.
struct MailSetupDraft: Equatable {
    private(set) var provider: EmailProvider = .gmail
    var email = ""
    var password = ""
    var imapHost = ""
    var imapPort = "993"
    var smtpHost = ""
    var smtpPort = "465"

    init() {
        select(.gmail)
    }

    /// The form for an account that is already saved; the password stays in
    /// the Keychain and is not shown.
    init(config: EmailAccountConfig) {
        provider = EmailProvider(rawValue: config.presetID) ?? .custom
        email = config.email
        imapHost = config.imapHost
        imapPort = String(config.imapPort)
        smtpHost = config.smtpHost
        smtpPort = String(config.smtpPort)
    }

    /// Switches the provider; a preset fills in its servers.
    mutating func select(_ newProvider: EmailProvider) {
        provider = newProvider
        if let preset = newProvider.preset {
            imapHost = preset.0
            imapPort = String(preset.1)
            smtpHost = preset.2
            smtpPort = String(preset.3)
        }
    }

    /// Everything but the password is there.
    var isComplete: Bool {
        let config = config
        return !config.email.isEmpty && !config.imapHost.isEmpty && !config.smtpHost.isEmpty
    }

    var config: EmailAccountConfig {
        let address = email.trimmingCharacters(in: .whitespaces)
        if let preset = provider.preset {
            return EmailAccountConfig(
                email: address,
                imapHost: preset.0,
                imapPort: preset.1,
                smtpHost: preset.2,
                smtpPort: preset.3,
                smtpUsesSTARTTLS: preset.4,
                presetID: provider.rawValue
            )
        }
        let smtp = UInt16(smtpPort) ?? 465
        return EmailAccountConfig(
            email: address,
            imapHost: imapHost.trimmingCharacters(in: .whitespaces),
            imapPort: UInt16(imapPort) ?? 993,
            smtpHost: smtpHost.trimmingCharacters(in: .whitespaces),
            smtpPort: smtp,
            smtpUsesSTARTTLS: smtp == 587,
            presetID: provider.rawValue
        )
    }
}

/// Why Connect or sign-in did not connect, in terms the form can say in
/// plain words.
enum MailSetupFailure: Equatable {
    /// The server answered and refused the address and password.
    case rejected
    /// The server could not be reached at all.
    case unreachable
    /// The account checked out but its secret could not be stored.
    case notSaved
    /// Anything else, in the server's own words.
    case other(String)
    /// The person pressed "Cancel" or "Deny" on the provider's page.
    case signInDenied
    /// Nobody came back from the browser in time.
    case signInTimedOut
    /// The provider's sign-in could not be reached.
    case signInUnreachable
    /// The port Pocket waits on for the browser is taken by another app
    /// (Yandex comes back to one fixed port).
    case signInPortInUse
    /// Nothing could open the provider's page.
    case signInBrowserUnavailable
    /// The provider refused the sign-in, or the mailbox did not open with
    /// the key it gave.
    case signInRefused
    /// Signing in again brought back another mailbox than the connected one.
    case signInWrongAccount(expected: String)
    /// Yandex gave a key but the mailbox refused it: its mail-client access
    /// (IMAP, "App passwords and OAuth tokens") is off, or the person signed
    /// in as another account than the address typed. Yandex answers both
    /// with the same "Invalid credentials or IMAP is disabled".
    case signInMailClientsOff

    /// A sign-in that ended without keys. nil for `.cancelled`: Pocket
    /// stopped waiting itself, there is nothing to tell.
    init?(signIn error: Error) {
        switch error {
        case MailSignInError.cancelled: return nil
        case MailSignInError.denied: self = .signInDenied
        case MailSignInError.timedOut: self = .signInTimedOut
        case MailSignInError.unreachable: self = .signInUnreachable
        case MailSignInError.portUnavailable: self = .signInPortInUse
        case MailSignInError.browserUnavailable: self = .signInBrowserUnavailable
        default: self = .signInRefused
        }
    }

    init(_ error: Error) {
        switch error {
        case MailError.authFailed: self = .rejected
        case MailError.badResponse(let message): self = .other(message)
        // Timeouts, dropped sockets, TLS and whatever the network layer
        // throws: the conversation with the server never got going.
        default: self = .unreachable
        }
    }
}

extension MailSetupFailure {
    /// What the form says, in the app's language. `passwordOffered` adds
    /// the way out by password to a refused sign-in.
    @MainActor
    func message(passwordOffered: Bool) -> String {
        switch self {
        case .rejected: L10n.t(.mailErrorRejected)
        case .unreachable: L10n.t(.mailErrorUnreachable)
        case .notSaved: L10n.t(.mailErrorNotSaved)
        case .other(let message): message
        case .signInDenied: L10n.t(.mailErrorSignInDenied)
        case .signInTimedOut: L10n.t(.mailErrorSignInTimedOut)
        case .signInUnreachable: L10n.t(.mailErrorSignInUnreachable)
        case .signInPortInUse: L10n.t(.mailErrorSignInPortInUse)
        case .signInBrowserUnavailable: L10n.t(.mailErrorSignInBrowserUnavailable)
        case .signInWrongAccount(let expected): L10n.f(.mailErrorSignInWrongAccount, expected)
        case .signInMailClientsOff: L10n.t(.mailErrorYandexMailClientsOff)
        case .signInRefused:
            passwordOffered
                ? L10n.t(.mailErrorSignInRefused) + " " + L10n.t(.mailErrorSignInOrPassword)
                : L10n.t(.mailErrorSignInRefused)
        }
    }
}

extension MailSignInError {
    /// The error in the app's language, for the status line and the send
    /// error outside setup; `errorDescription` stays for log lines.
    @MainActor
    var message: String {
        switch self {
        case .accessRevoked: L10n.t(.mailSignedOut)
        case .notSignInCapable: L10n.t(.mailSignInNotAvailable)
        default: (MailSetupFailure(signIn: self) ?? .signInRefused).message(passwordOffered: false)
        }
    }

    /// `error` in the app's language when it is a sign-in error, else in
    /// its own words as before.
    @MainActor
    static func message(for error: Error) -> String {
        (error as? MailSignInError)?.message ?? error.localizedDescription
    }
}

/// The clipboard as mail setup sees it.
@MainActor
protocol MailSetupPasteboard: AnyObject {
    /// Changes whenever something new is copied.
    var changeCount: Int { get }
    func readText() -> String?
}

@MainActor
final class SystemMailSetupPasteboard: MailSetupPasteboard {
    var changeCount: Int { NSPasteboard.general.changeCount }
    func readText() -> String? { NSPasteboard.general.string(forType: .string) }
}

/// The provider's sign-in as mail setup sees it. Injected like the probe,
/// so tests play the browser.
struct MailSetupSignIn {
    /// This build can sign in at the provider: it has an identifier there.
    var isAvailable: @MainActor (EmailProvider) -> Bool
    /// Opens the provider's page and waits for the person to finish there.
    /// `loginHint` is the address when one is known.
    var start: @MainActor (EmailProvider, _ loginHint: String?) async throws -> MailSignInResult
    /// Stops the wait; the pending `start` throws `MailSignInError.cancelled`.
    var cancel: @MainActor () -> Void

    /// A build with no sign-in at all.
    static let unavailable = MailSetupSignIn(
        isAvailable: { _ in false },
        start: { _, _ in throw MailSignInError.notSignInCapable },
        cancel: {}
    )
}

/// Mail setup inside the Mail module, from "Add mail" to a connected
/// account. It outlives the panel — the user leaves for the browser to get
/// an app password and comes back to the same step — so it lives with the
/// mail service, not in a view. Nothing here is written to disk: the
/// password reaches the Keychain only through `onConnected`.
///
/// While setup waits for a password it watches the clipboard and takes a
/// copied app password by itself (see `EmailProvider.appPassword(in:)`).
/// The watch is on only in that state: not before `begin()`, not while
/// connecting, not after connecting or `cancel()`, and never for a
/// provider without an app-password format.
///
/// A provider Pocket can sign in at offers two routes: its sign-in first
/// (`route == .signIn`, the choice screen) and the password setup under it.
/// The person picks; nothing switches route by itself. The clipboard is
/// never watched on the sign-in route. Outlook offers its sign-in only, and
/// in a build without Microsoft's identifier nothing at all.
@MainActor
@Observable
final class MailSetupFlow {
    enum Phase: Equatable {
        /// Setup is not open.
        case idle
        case editing
        case connecting
        /// The provider's page is open in the browser; Pocket waits for the
        /// person to finish there.
        case waitingForBrowser
        /// Connect failed; the form is editable and keeps what was typed.
        case failed(MailSetupFailure)
    }

    /// The two ways to connect a mailbox.
    enum Route: Equatable {
        /// "Sign in with …" at the provider.
        case signIn
        /// Address and (app) password.
        case password
    }

    typealias Probe = @MainActor (EmailAccountConfig, MailCredential) async -> Result<Void, Error>

    private(set) var phase: Phase = .idle {
        didSet { syncWatch() }
    }

    var draft = MailSetupDraft() {
        didSet {
            guard draft != oldValue else { return }
            if draft.provider != oldValue.provider {
                route = firstRoute
            }
            // The reason belongs to what was checked; an edit makes it stale.
            if case .failed = phase { phase = .editing }
            syncWatch()
        }
    }

    /// The route on screen; the provider's first one until the person
    /// picks another.
    private(set) var route: Route = .password {
        didSet { syncWatch() }
    }

    /// The clipboard is being watched for an app password right now.
    private(set) var isWatching = false

    /// Stores the checked account; false when it could not be stored.
    @ObservationIgnored var onConnected: ((EmailAccountConfig, String) -> Bool)?
    /// Stores a checked signed-in account with its keys; false when they
    /// could not be stored.
    @ObservationIgnored var onSignedIn: ((EmailAccountConfig, MailSignInResult) -> Bool)?
    /// Called with the copied text a password was taken from, so Clipboard
    /// history can leave it out.
    @ObservationIgnored var onPasswordPickedUp: ((String) -> Void)?

    @ObservationIgnored private let pasteboard: MailSetupPasteboard
    @ObservationIgnored private let pollInterval: Duration?
    @ObservationIgnored private let probe: Probe
    @ObservationIgnored private let signInPort: MailSetupSignIn
    /// Bumped by every sign-in and every way out of one, so an answer that
    /// arrives after the person moved on is dropped.
    @ObservationIgnored private var signInAttempt = 0
    /// Signing in again: the address the sign-in must come back with.
    @ObservationIgnored private var expectedAddress: String?
    @ObservationIgnored private var watchTask: Task<Void, Never>?
    @ObservationIgnored private var lastChangeCount = 0
    /// The password the clipboard gave, while the field still holds it.
    private var pickedUpPassword: String?

    /// `pollInterval` nil leaves the watch to explicit `checkClipboard()`
    /// calls (tests).
    init(
        pasteboard: MailSetupPasteboard,
        pollInterval: Duration? = .milliseconds(500),
        signIn: MailSetupSignIn = .unavailable,
        probe: @escaping Probe
    ) {
        self.pasteboard = pasteboard
        self.pollInterval = pollInterval
        self.signInPort = signIn
        self.probe = probe
        route = firstRoute
    }

    var isActive: Bool { phase != .idle }

    /// The routes the chosen provider offers, the first one first on
    /// screen. Sign-in only where this build has the provider's identifier.
    var routes: [Route] {
        let provider = draft.provider
        var routes: [Route] = []
        if offersSignIn(provider) { routes.append(.signIn) }
        if provider.offersPassword { routes.append(.password) }
        return routes
    }

    /// This build can sign in at `provider`: it has the provider's
    /// identifier. Without it "Sign in" and "Sign in again" are a plain
    /// line saying so, not a button.
    func offersSignIn(_ provider: EmailProvider) -> Bool {
        provider.signInProvider != nil && signInPort.isAvailable(provider)
    }

    /// Sign-in where none is offered: the choice screen then says that
    /// sign-in is not available in this build.
    private var firstRoute: Route { routes.first ?? .signIn }

    var canConnect: Bool {
        guard route == .password else { return false }
        switch phase {
        case .editing, .failed: return draft.isComplete && !draft.password.isEmpty
        case .idle, .connecting, .waitingForBrowser: return false
        }
    }

    /// The provider does not tell the address (Yandex), so the sign-in
    /// route asks for it before the button.
    var signInNeedsAddress: Bool {
        draft.provider.signInProvider?.addressSource == .loginHint
    }

    var canSignIn: Bool {
        guard route == .signIn, routes.contains(.signIn) else { return false }
        if signInNeedsAddress, !draft.config.email.contains("@") { return false }
        switch phase {
        case .editing, .failed: return true
        case .idle, .connecting, .waitingForBrowser: return false
        }
    }

    /// The password in the field came from the clipboard, not from typing.
    var passwordWasPickedUp: Bool {
        pickedUpPassword != nil && pickedUpPassword == draft.password
    }

    // MARK: - Steps

    /// Opens setup; with a saved account, for that account. A password
    /// account comes back on the password route with its address filled in.
    /// A signed-in account comes back on its sign-in, which must then
    /// return the same address.
    func begin(from config: EmailAccountConfig? = nil) {
        guard phase == .idle else { return }
        if let config {
            draft = MailSetupDraft(config: config)
            switch config.auth {
            case .password: choose(.password)
            case .signIn: expectedAddress = config.email
            }
        }
        phase = .editing
    }

    func select(_ provider: EmailProvider) {
        draft.select(provider)
    }

    /// The person picks a route; only one the provider offers.
    func choose(_ newRoute: Route) {
        guard routes.contains(newRoute), newRoute != route else { return }
        if phase == .waitingForBrowser { stopWaiting() }
        route = newRoute
        // The reason belongs to the other route.
        if case .failed = phase { phase = .editing }
        if phase == .waitingForBrowser { phase = .editing }
    }

    /// Closes setup and forgets everything typed, the password included.
    func cancel() {
        if phase == .waitingForBrowser { stopWaiting() }
        signInAttempt += 1
        expectedAddress = nil
        phase = .idle
        draft = MailSetupDraft()
        route = firstRoute
        pickedUpPassword = nil
    }

    /// Checks the account with the server. Success stores it and ends
    /// setup; failure keeps the form as it is and says why.
    func connect() async {
        guard canConnect else { return }
        let config = draft.config
        let password = draft.password
        phase = .connecting
        let result = await probe(config, .password(password))
        // Cancelled (or connected from Settings) in the meantime.
        guard phase == .connecting else { return }
        switch result {
        case .success:
            if onConnected?(config, password) ?? false {
                cancel()
            } else {
                phase = .failed(.notSaved)
            }
        case .failure(let error):
            phase = .failed(MailSetupFailure(error))
        }
    }

    // MARK: - Sign-in

    /// Opens the provider's page and waits. A finished sign-in is checked
    /// with the new access key the way Connect checks a password; only a
    /// mailbox that opens is handed over, as a signed-in account. Any other
    /// end returns to the choice with a reason.
    func signIn() async {
        guard canSignIn else { return }
        let provider = draft.provider
        let address = draft.email.trimmingCharacters(in: .whitespaces)
        signInAttempt += 1
        let attempt = signInAttempt
        phase = .waitingForBrowser
        let result: MailSignInResult
        do {
            result = try await signInPort.start(provider, address.isEmpty ? nil : address)
        } catch {
            guard attempt == signInAttempt else { return }
            phase = MailSetupFailure(signIn: error).map(Phase.failed) ?? .editing
            return
        }
        guard attempt == signInAttempt else { return }
        if let expectedAddress, result.email.lowercased() != expectedAddress.lowercased() {
            phase = .failed(.signInWrongAccount(expected: expectedAddress))
            return
        }
        var config = draft.config
        // Signing in again keeps the address as it was saved, whatever the
        // case the provider spells it in.
        config.email = expectedAddress ?? result.email
        config.auth = .signIn
        phase = .connecting
        let check = await probe(config, .accessToken(result.accessToken.value))
        guard attempt == signInAttempt, phase == .connecting else { return }
        switch check {
        case .success:
            if onSignedIn?(config, result) ?? false {
                cancel()
            } else {
                phase = .failed(.notSaved)
            }
        case .failure(let error):
            let failure = MailSetupFailure(error)
            guard failure == .rejected else {
                phase = .failed(failure)
                return
            }
            phase = .failed(provider == .yandex ? .signInMailClientsOff : .signInRefused)
        }
    }

    /// "Sign in again" for a saved signed-in account whose access is gone:
    /// whatever setup was open gives way, and the sign-in must come back
    /// with that account's address. Nothing new starts while a sign-in is
    /// under way.
    func signInAgain(as config: EmailAccountConfig) async {
        guard phase != .waitingForBrowser, phase != .connecting else { return }
        cancel()
        begin(from: config)
        expectedAddress = config.email
        choose(.signIn)
        await signIn()
    }

    /// "Cancel" while waiting for the browser: back to the choice, quietly.
    func cancelSignIn() {
        guard phase == .waitingForBrowser else { return }
        stopWaiting()
        phase = .editing
    }

    private func stopWaiting() {
        signInAttempt += 1
        signInPort.cancel()
    }

    // MARK: - Clipboard watch

    private var isWaitingForPassword: Bool {
        guard route == .password else { return false }
        switch phase {
        // A filled field is not waiting: a later copy must not replace it.
        case .editing: return draft.provider.appPasswordURL != nil && draft.password.isEmpty
        // The password that was just refused may be replaced by a new one.
        case .failed: return draft.provider.appPasswordURL != nil
        case .idle, .connecting, .waitingForBrowser: return false
        }
    }

    private func syncWatch() {
        let shouldWatch = isWaitingForPassword
        guard shouldWatch != isWatching else { return }
        isWatching = shouldWatch
        watchTask?.cancel()
        watchTask = nil
        guard shouldWatch else { return }
        // Only what is copied from now on counts.
        lastChangeCount = pasteboard.changeCount
        guard let pollInterval else { return }
        watchTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: pollInterval)
                guard !Task.isCancelled else { return }
                self?.checkClipboard()
            }
        }
    }

    /// One look at the clipboard: a newly copied app password of the chosen
    /// provider goes into the password field, anything else is left alone.
    func checkClipboard() {
        guard isWatching else { return }
        let changeCount = pasteboard.changeCount
        guard changeCount != lastChangeCount else { return }
        lastChangeCount = changeCount
        guard let copied = pasteboard.readText(),
              let password = draft.provider.appPassword(in: copied)
        else { return }
        pickedUpPassword = password
        draft.password = password
        onPasswordPickedUp?(copied)
    }
}
