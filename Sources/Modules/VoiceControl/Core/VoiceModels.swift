import CoreGraphics
import Foundation

// Voice control's shared vocabulary. Pure value types and the three seams
// the command loop talks through (screen, hands, decision model), so the
// loop runs in unit tests against fakes. See docs/plan-voice-control.md.

/// One thing on screen the user could act on, read through Accessibility.
struct ScreenElement: Equatable, Sendable {
    /// Stable within one snapshot only: the index the reader gave it. The
    /// performer maps it back to its AXUIElement.
    var id: Int
    /// AX role without the "AX" prefix: "Button", "TextField", "MenuItem",
    /// "Row", "Cell", "Link", "CheckBox", "MenuBarItem", …
    var role: String
    /// What a person would call it: title, description, value, placeholder
    /// or the first text inside — whichever is set first.
    var label: String
    /// Current text value for fields, nil otherwise.
    var value: String?
    /// Screen frame in global, top-left-origin coordinates (AX space).
    var frame: CGRect
    /// Takes text (fields, text areas, search fields).
    var isTextInput: Bool
    /// Has keyboard focus.
    var isFocused: Bool
}

/// What Pocket sees before each step.
struct ScreenSnapshot: Equatable, Sendable {
    /// Frontmost app's display name, nil when none.
    var frontmostApp: String?
    var frontmostBundleID: String?
    /// Title of the frontmost window, if any.
    var windowTitle: String?
    /// Actionable elements, most relevant first, already capped.
    var elements: [ScreenElement]
    /// Display names of running regular apps (Dock apps).
    var runningApps: [String]

    static let empty = ScreenSnapshot(
        frontmostApp: nil, frontmostBundleID: nil, windowTitle: nil, elements: [], runningApps: []
    )
}

/// An installed app Pocket may launch.
struct LaunchableApp: Equatable, Sendable {
    var name: String
    var bundleID: String?
    var url: URL
}

/// A key Pocket may press on its own.
enum VoiceKey: String, Equatable, Sendable, CaseIterable {
    case returnKey = "return"
    case tab
    case escape
    case down
    case up
    /// ⌘L: the address bar in browsers.
    case addressBar = "cmd_l"
    /// ⌘F: find / search in the app.
    case find = "cmd_f"
    /// ⌘T: a new tab.
    case newTab = "cmd_t"
}

/// One step Pocket performs. Text is always a fragment of the user's
/// phrase, never model-written.
enum VoiceAction: Equatable, Sendable {
    case launch(LaunchableApp)
    case activate(appName: String)
    case quit(appName: String)
    /// AXPress (falls back to a visible synthesized click).
    case press(ScreenElement)
    /// Set a field's value (falls back to click + typing).
    case fill(ScreenElement, text: String)
    /// Type into whatever has focus.
    case type(text: String)
    case key(VoiceKey)
}

/// Why Pocket wants a ⏎ / Esc before a step.
enum RiskKind: Equatable, Sendable {
    case send
    case delete
    case discard
}

/// A step that ran, for the next decision's context and the final summary.
struct VoiceStepRecord: Equatable, Sendable {
    var action: VoiceAction
    /// One-line human description ("Opened Telegram").
    var summary: String
    var succeeded: Bool
    /// The focused text field when a `.type` step ran (what the text went
    /// into), nil otherwise.
    var field: ScreenElement?

    init(action: VoiceAction, summary: String, succeeded: Bool, field: ScreenElement? = nil) {
        self.action = action
        self.summary = summary
        self.succeeded = succeeded
        self.field = field
    }
}

/// How a command ended.
enum VoiceRunOutcome: Equatable, Sendable {
    case done(steps: [VoiceStepRecord])
    /// Low confidence, no options left, or a failed step.
    case stuck(steps: [VoiceStepRecord], reason: String)
    case stepLimit(steps: [VoiceStepRecord])
    /// Esc, or the user declined a confirmation.
    case cancelled(steps: [VoiceStepRecord])
    /// Network / key / server error from the decision model.
    case failed(steps: [VoiceStepRecord], message: String)
}

/// Live progress the capsule shows.
enum VoiceRunEvent: Equatable, Sendable {
    /// About to perform ("Opening Telegram").
    case performing(String)
    /// Waiting for ⏎ / Esc before a risky step.
    case confirming(String, RiskKind)
    case thinking
}

// MARK: - Seams

/// Reads the screen. The live one walks Accessibility.
@MainActor
protocol ScreenReading {
    func snapshot() async -> ScreenSnapshot
    func installedApps() async -> [LaunchableApp]
}

/// Performs steps. The live one uses NSWorkspace, Accessibility and
/// synthesized input.
@MainActor
protocol ActionPerforming {
    /// True when the step visibly took effect (or is assumed to).
    func perform(_ action: VoiceAction) async -> Bool
}

/// One `choice` question for the decision model.
struct DecisionQuestion: Equatable, Sendable {
    var instructions: String
    /// Option key (1–64 ASCII letters/digits/_/-) → description.
    var options: [(key: String, description: String)]

    static func == (lhs: DecisionQuestion, rhs: DecisionQuestion) -> Bool {
        lhs.instructions == rhs.instructions
            && lhs.options.map(\.key) == rhs.options.map(\.key)
            && lhs.options.map(\.description) == rhs.options.map(\.description)
    }
}

/// The model's pick for one question.
struct DecisionAnswer: Equatable, Sendable {
    var choice: String
    /// Confidence of the winning pick, 0…1.
    var confidence: Double
}

/// Asks the decision model (Jev). Questions keyed by question id; a
/// question missing from the result was not answered (refusal).
protocol DecisionMaking: Sendable {
    func decide(
        state: String,
        questions: [String: DecisionQuestion]
    ) async throws -> [String: DecisionAnswer]
}

/// Asks the user ⏎ / Esc. True = go ahead.
@MainActor
protocol StepConfirming {
    func confirm(_ prompt: String, risk: RiskKind) async -> Bool
}
