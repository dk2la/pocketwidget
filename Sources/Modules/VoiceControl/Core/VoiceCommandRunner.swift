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
    /// Sees every decision: the step number, what was asked, the answers.
    var trace: ((Int, VoiceStepPlan, [String: DecisionAnswer]) -> Void)?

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
        let installed = await screen.installedApps()
        var steps: [VoiceStepRecord] = []
        let parts = VoicePhrase.parts(of: command)
        var workingOn: String? = parts.count > 1 ? parts.first : nil

        for index in 0..<maxSteps {
            if index > 0 { await settle() }
            if Task.isCancelled { return .cancelled(steps: steps) }

            let snapshot = await screen.snapshot()
            if Task.isCancelled { return .cancelled(steps: steps) }
            let apps = AppMatcher.matches(phrase: command, installed: installed, running: snapshot.runningApps)
            let plan = VoiceOptions.plan(
                command: command, snapshot: snapshot, apps: apps, fragments: fragments, history: steps,
                parts: parts, workingOn: workingOn
            )

            onEvent(.thinking)
            let answers: [String: DecisionAnswer]
            do {
                answers = try await decider.decide(state: plan.state, questions: plan.questions)
            } catch {
                if Task.isCancelled || error is CancellationError { return .cancelled(steps: steps) }
                return .failed(steps: steps, message: (error as? JevError)?.message(in: language) ?? error.localizedDescription)
            }
            if Task.isCancelled { return .cancelled(steps: steps) }
            workingOn = VoiceOptions.workingOn(answers, parts: parts) ?? workingOn
            trace?(index, plan, answers)

            let action: VoiceAction
            switch plan.resolve(answers) {
            case .unanswered:
                return await stuck(command: command, steps: steps, in: language, fallback: VoiceText.unsure(in: language))
            case .done(let confidence):
                guard confidence >= minConfidence else {
                    return await stuck(command: command, steps: steps, in: language, fallback: VoiceText.unsure(in: language))
                }
                return .done(steps: steps)
            case let .action(picked, confidence):
                guard confidence >= minConfidence else {
                    return await stuck(command: command, steps: steps, in: language, fallback: VoiceText.unsure(in: language))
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
            guard succeeded else { return await stuck(command: command, steps: steps, in: language, fallback: summary) }
            if Task.isCancelled { return .cancelled(steps: steps) }
        }
        return .stepLimit(steps: steps)
    }

    // MARK: - Where it got stuck

    static let remainingQuestion = "remaining"

    /// Stuck, with the reason naming the part of the command not done yet
    /// ("stuck at “open the chat with Masha”"). One more decision request
    /// picks it from the command's parts — Jev still only chooses. A command
    /// of one part, a failed request or a low-confidence pick keeps
    /// `fallback`.
    private func stuck(command: String, steps: [VoiceStepRecord], in language: AppLanguage, fallback: String) async -> VoiceRunOutcome {
        var parts = VoicePhrase.parts(of: command)
        guard parts.count > 1, !Task.isCancelled else { return .stuck(steps: steps, reason: fallback) }
        if !parts.contains(command) { parts.append(command) }
        parts = Array(parts.prefix(VoiceOptions.maxOptions))
        let question = DecisionQuestion(
            instructions: "Which part of the user's command has NOT been done yet, given the steps already done? "
                + "Choose the earliest part that is still not done; choose the whole command when nothing of it is done.",
            options: parts.enumerated().map { (key: "p_\($0.offset)", description: "“\($0.element)”") }
        )
        let state: [String: Any] = [
            "command": command,
            "steps_done": steps.filter(\.succeeded).map(\.summary),
            "task": "The command got stuck. Tell which part of it is still left to do.",
        ]
        let stateText = (try? JSONSerialization.data(withJSONObject: state, options: [.sortedKeys]))
            .flatMap { String(bytes: $0, encoding: .utf8) } ?? "{}"
        guard let answers = try? await decider.decide(state: stateText, questions: [Self.remainingQuestion: question]) else {
            return Task.isCancelled ? .cancelled(steps: steps) : .stuck(steps: steps, reason: fallback)
        }
        if Task.isCancelled { return .cancelled(steps: steps) }
        guard let pick = answers[Self.remainingQuestion], pick.confidence >= minConfidence,
              pick.choice.hasPrefix("p_"), let index = Int(pick.choice.dropFirst(2)), parts.indices.contains(index)
        else { return .stuck(steps: steps, reason: fallback) }
        return .stuck(steps: steps, reason: VoiceText.stuckAt(parts[index], in: language))
    }
}
