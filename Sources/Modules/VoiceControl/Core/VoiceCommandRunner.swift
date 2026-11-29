import Foundation

/// Runs one spoken command: look at the screen, ask Jev for the next step,
/// confirm it if risky, perform it, repeat until done, stuck, stopped or
/// out of steps. Undoes nothing. Cancel the calling task to stop (Esc).
@MainActor
final class VoiceCommandRunner {
    private let screen: ScreenReading
    private let hands: ActionPerforming
    private let decider: DecisionMaking
    private let confirmer: StepConfirming
    private let maxSteps: Int
    private let minConfidence: Double
    private let settle: @Sendable () async -> Void

    init(
        screen: ScreenReading,
        hands: ActionPerforming,
        decider: DecisionMaking,
        confirmer: StepConfirming,
        maxSteps: Int = 40,
        minConfidence: Double = 0.35,
        settle: @escaping @Sendable () async -> Void = { try? await Task.sleep(for: .milliseconds(350)) }
    ) {
        self.screen = screen
        self.hands = hands
        self.decider = decider
        self.confirmer = confirmer
        self.maxSteps = maxSteps
        self.minConfidence = minConfidence
        self.settle = settle
    }

    func run(phrase: String, onEvent: @escaping @MainActor (VoiceRunEvent) -> Void) async -> VoiceRunOutcome {
        let language = VoiceText.language
        let command = VoicePhrase.clean(phrase)
        guard !command.isEmpty else {
            return .stuck(steps: [], reason: VoiceText.noCommand(in: language))
        }
        let fragments = PhraseFragments.candidates(from: command)
        let installed = screen.installedApps()
        var steps: [VoiceStepRecord] = []

        for index in 0..<maxSteps {
            if index > 0 { await settle() }
            if Task.isCancelled { return .cancelled(steps: steps) }

            let snapshot = await screen.snapshot()
            if Task.isCancelled { return .cancelled(steps: steps) }
            let apps = AppMatcher.matches(phrase: command, installed: installed, running: snapshot.runningApps)
            let plan = VoiceOptions.plan(command: command, snapshot: snapshot, apps: apps, fragments: fragments, history: steps)

            onEvent(.thinking)
            let answers: [String: DecisionAnswer]
            do {
                answers = try await decider.decide(state: plan.state, questions: plan.questions)
            } catch {
                if Task.isCancelled || error is CancellationError { return .cancelled(steps: steps) }
                return .failed(steps: steps, message: (error as? JevError)?.message(in: language) ?? error.localizedDescription)
            }
            if Task.isCancelled { return .cancelled(steps: steps) }

            let action: VoiceAction
            switch plan.resolve(answers) {
            case .unanswered:
                return .stuck(steps: steps, reason: VoiceText.unsure(in: language))
            case .done(let confidence):
                guard confidence >= minConfidence else {
                    return .stuck(steps: steps, reason: VoiceText.unsure(in: language))
                }
                return .done(steps: steps)
            case let .action(picked, confidence):
                guard confidence >= minConfidence else {
                    return .stuck(steps: steps, reason: VoiceText.unsure(in: language))
                }
                action = picked
            }

            if let risk = RiskClassifier.risk(of: action, history: steps) {
                let prompt = VoiceText.confirmPrompt(risk, in: language)
                onEvent(.confirming(prompt, risk))
                let approved = await confirmer.confirm(prompt, risk: risk)
                if Task.isCancelled || !approved { return .cancelled(steps: steps) }
            }

            onEvent(.performing(VoiceText.performing(action, in: language)))
            let succeeded = await hands.perform(action)
            let summary = succeeded ? VoiceText.performed(action, in: language) : VoiceText.failed(action, in: language)
            let field: ScreenElement? = if case .type = action {
                snapshot.elements.first { $0.isFocused && $0.isTextInput }
            } else {
                nil
            }
            steps.append(VoiceStepRecord(action: action, summary: summary, succeeded: succeeded, field: field))
            guard succeeded else { return .stuck(steps: steps, reason: summary) }
            if Task.isCancelled { return .cancelled(steps: steps) }
        }
        return .stepLimit(steps: steps)
    }
}
