import Foundation

/// What Jev's answers meant.
enum VoicePick: Equatable, Sendable {
    case done(confidence: Double)
    case action(VoiceAction, confidence: Double)
    /// Refusal, a missing text pick, or a key Pocket did not offer.
    case unanswered
}

/// One decision request and the way back from its answers to a step.
struct VoiceStepPlan: Sendable {
    /// JSON object text: command, screen, steps so far, task.
    var state: String
    var questions: [String: DecisionQuestion]
    var fragments: [String]
    fileprivate var targets: [String: Target]

    fileprivate enum Target: Sendable {
        case done
        case action(VoiceAction)
        case fill(ScreenElement)
        case type
    }

    func resolve(_ answers: [String: DecisionAnswer]) -> VoicePick {
        guard let step = answers[VoiceOptions.stepQuestion], let target = targets[step.choice] else {
            return .unanswered
        }
        switch target {
        case .done: return .done(confidence: step.confidence)
        case .action(let action): return .action(action, confidence: step.confidence)
        case .fill, .type:
            guard let text = answers[VoiceOptions.textQuestion],
                  text.choice.hasPrefix("t_"),
                  let index = Int(text.choice.dropFirst(2)),
                  fragments.indices.contains(index)
            else { return .unanswered }
            let confidence = min(step.confidence, text.confidence)
            if case .fill(let element) = target {
                return .action(.fill(element, text: fragments[index]), confidence: confidence)
            }
            return .action(.type(text: fragments[index]), confidence: confidence)
        }
    }
}

/// Builds the per-step questions for Jev from what is on screen.
enum VoiceOptions {
    static let stepQuestion = "step"
    static let textQuestion = "text"
    /// Jev's cap on options per choice question.
    static let maxOptions = 255

    static func plan(
        command: String,
        snapshot: ScreenSnapshot,
        apps: [AppMatch],
        fragments: [String],
        history: [VoiceStepRecord]
    ) -> VoiceStepPlan {
        let fragments = Array(fragments.prefix(maxOptions))
        let canType = !fragments.isEmpty
        var options: [(key: String, description: String)] = []
        var targets: [String: VoiceStepPlan.Target] = [:]
        func add(_ key: String, _ description: String, _ target: VoiceStepPlan.Target) {
            options.append((key, description))
            targets[key] = target
        }

        add("done", "Done: everything the command asks for is already complete", .done)
        for (index, match) in apps.enumerated() {
            if match.isRunning {
                if match.name != snapshot.frontmostApp {
                    add("activate_\(index)", "Switch to \(match.name)", .action(.activate(appName: match.name)))
                }
                add("quit_\(index)", "Quit \(match.name)", .action(.quit(appName: match.name)))
            } else if let app = match.app {
                add("launch_\(index)", "Open \(match.name) (not running yet)", .action(.launch(app)))
            }
        }
        let focused = snapshot.elements.first { $0.isFocused && $0.isTextInput }
        if canType, let focused {
            add("type", "Type text into the focused field \(quoted(focused.label))", .type)
        }
        let keys: [(VoiceKey, String)] = [
            (.returnKey, "Press Return (confirm, submit or send what was typed)"),
            (.tab, "Press Tab (move to the next field)"),
            (.escape, "Press Escape (close or cancel)"),
            (.down, "Press Down arrow (next item in a list)"),
            (.up, "Press Up arrow (previous item in a list)"),
        ]
        let keyCount = keys.count
        let place = snapshot.frontmostApp.map { " in \($0)" } ?? ""
        for element in snapshot.elements {
            let wantsFill = canType && element.isTextInput
            guard options.count + (wantsFill ? 2 : 1) + keyCount <= maxOptions else { break }
            add("press_\(element.id)", pressDescription(element, place: place), .action(.press(element)))
            if wantsFill {
                add("fill_\(element.id)", fillDescription(element), .fill(element))
            }
        }
        for (key, description) in keys {
            add("key_\(key == .returnKey ? "return" : key.rawValue)", description, .action(.key(key)))
        }

        var questions = [
            stepQuestion: DecisionQuestion(
                instructions: "What is the single next step toward the user's command, given what is on screen and the steps "
                    + "already done? Choose done only when everything the command asks for is complete.",
                options: options
            ),
        ]
        if targets.values.contains(where: { if case .fill = $0 { true } else if case .type = $0 { true } else { false } }) {
            questions[textQuestion] = DecisionQuestion(
                instructions: "If the next step types text, which fragment of the user's command is exactly the text to type "
                    + "(a name to search for, or the message itself, without the command words around it)?",
                options: fragments.enumerated().map { (key: "t_\($0.offset)", description: quoted($0.element)) }
            )
        }
        return VoiceStepPlan(
            state: state(command: command, snapshot: snapshot, focused: focused, history: history),
            questions: questions,
            fragments: fragments,
            targets: targets
        )
    }

    // MARK: - Text

    private static func state(command: String, snapshot: ScreenSnapshot, focused: ScreenElement?, history: [VoiceStepRecord]) -> String {
        var object: [String: Any] = [
            "command": command,
            "steps_done": history.map(\.summary),
            "task": "Pick the next single step that moves toward the command, or done when the command is fully complete. "
                + "Do not repeat steps that are already done.",
        ]
        object["frontmost_app"] = snapshot.frontmostApp
        object["window_title"] = snapshot.windowTitle
        object["focused_field"] = focused.map { $0.label }
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(bytes: data, encoding: .utf8) ?? "{}"
    }

    private static func pressDescription(_ element: ScreenElement, place: String) -> String {
        let verb = element.isTextInput ? "Click" : "Press"
        var text = "\(verb) \(roleName(element.role)) \(quoted(element.label.isEmpty ? "unlabeled" : element.label))\(place)"
        if element.isFocused { text += " (focused)" }
        return text
    }

    private static func fillDescription(_ element: ScreenElement) -> String {
        let now = (element.value ?? "").isEmpty ? "now empty" : "now: \(quoted(element.value ?? ""))"
        return "Type into \(roleName(element.role)) \(quoted(element.label.isEmpty ? "unlabeled" : element.label)) (\(now))"
    }

    private static func roleName(_ role: String) -> String {
        switch role {
        case "Button", "PopUpButton", "MenuButton": "button"
        case "TextField", "TextArea", "SearchField", "ComboBox": "field"
        case "MenuItem": "menu item"
        case "MenuBarItem": "menu"
        case "CheckBox": "checkbox"
        case "RadioButton": "option"
        case "Row": "row"
        case "Cell": "cell"
        case "Link": "link"
        case "Tab": "tab"
        default: role.lowercased()
        }
    }

    private static func quoted(_ text: String) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ")
        return "“\(flat.count > 80 ? String(flat.prefix(79)) + "…" : flat)”"
    }
}
