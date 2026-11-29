// ============================================================================
// TEMPORARY STUBS — DELETE THIS FILE AT MERGE.
//
// Stand-ins for the voice engine pieces built on other branches (the
// command loop, the Jev client, the Accessibility reader and performer,
// the outcome summary), so the UI branch compiles on its own. The real
// types keep exactly these signatures.
// ============================================================================
import Foundation

@MainActor
final class VoiceCommandRunner {
    init(
        screen: any ScreenReading,
        hands: any ActionPerforming,
        decider: any DecisionMaking,
        confirmer: any StepConfirming,
        maxSteps: Int = 40,
        minConfidence: Double = 0.35
    ) {}

    func run(phrase: String, onEvent: @escaping @MainActor (VoiceRunEvent) -> Void) async -> VoiceRunOutcome {
        onEvent(.thinking)
        try? await Task.sleep(for: .seconds(1))
        if Task.isCancelled { return .cancelled(steps: []) }
        onEvent(.performing("Working on “\(phrase)”"))
        try? await Task.sleep(for: .seconds(1))
        if Task.isCancelled { return .cancelled(steps: []) }
        return .stuck(steps: [], reason: "the voice engine is not built yet")
    }
}

struct JevClient: DecisionMaking {
    init(apiKey: String) {}

    func decide(state: String, questions: [String: DecisionQuestion]) async throws -> [String: DecisionAnswer] {
        [:]
    }
}

extension VoiceRunOutcome {
    var summaryLine: String {
        switch self {
        case .done: "Done"
        case .stuck(_, let reason): "Stuck · \(reason)"
        case .stepLimit: "Too many steps"
        case .cancelled: "Stopped"
        case .failed(_, let message): message
        }
    }
}

@MainActor
final class AXElementRegistry {
    init() {}
}

@MainActor
final class AccessibilityScreenReader: ScreenReading {
    init(registry: AXElementRegistry) {}

    func snapshot() async -> ScreenSnapshot { .empty }
    func installedApps() -> [LaunchableApp] { [] }
}

@MainActor
final class VoiceActionPerformer: ActionPerforming {
    init(registry: AXElementRegistry) {}

    func perform(_ action: VoiceAction) async -> Bool { false }
}
