import Foundation

/// The capsule's words: progress ("Opening Telegram"), step summaries
/// ("Opened Telegram"), the confirm prompt and the final line. Pure: the
/// language is passed in; the `@MainActor` helpers read `L10n.shared`.
enum VoiceText {
    static func performing(_ action: VoiceAction, in language: AppLanguage) -> String {
        phrase(action, .performing, in: language)
    }

    static func performed(_ action: VoiceAction, in language: AppLanguage) -> String {
        phrase(action, .performed, in: language)
    }

    /// Stuck reason when a step did not take effect.
    static func failed(_ action: VoiceAction, in language: AppLanguage) -> String {
        fill(L10nKey.voiceDidntWork.text(in: language), performing(action, in: language))
    }

    static func confirmPrompt(_ risk: RiskKind, in language: AppLanguage) -> String {
        let question: L10nKey = switch risk {
        case .send: .voiceConfirmSend
        case .delete: .voiceConfirmDelete
        case .discard: .voiceConfirmDiscard
        }
        return question.text(in: language) + " ⏎ / Esc"
    }

    /// Stuck reason naming the part of the command not done yet.
    static func stuckAt(_ part: String, in language: AppLanguage) -> String {
        fill(L10nKey.voiceStuckAt.text(in: language), quoted(part))
    }

    static func unsure(in language: AppLanguage) -> String { L10nKey.voiceUnsure.text(in: language) }
    static func noCommand(in language: AppLanguage) -> String { L10nKey.voiceNotHeard.text(in: language) }

    static func summaryLine(_ outcome: VoiceRunOutcome, in language: AppLanguage) -> String {
        func line(_ steps: [VoiceStepRecord], keep: Int, then tail: String?) -> String {
            var parts = steps.filter(\.succeeded).suffix(keep).map(\.summary)
            if let tail { parts.append(tail) }
            return parts.joined(separator: " · ")
        }
        switch outcome {
        case .done(let steps):
            let text = line(steps, keep: 3, then: nil)
            return text.isEmpty ? L10nKey.voiceDone.text(in: language) : text
        case let .stuck(steps, reason): return line(steps, keep: 2, then: reason)
        case .stepLimit(let steps): return line(steps, keep: 2, then: L10nKey.voiceStepLimit.text(in: language))
        case .cancelled(let steps):
            // "Stopped" alone; "… · stopped" after the steps.
            let stopped = L10nKey.voiceStopped.text(in: language)
            let tail = steps.contains(where: \.succeeded) ? stopped.lowercased(with: Locale(identifier: language.rawValue)) : stopped
            return line(steps, keep: 2, then: tail)
        case let .failed(steps, message): return line(steps, keep: 2, then: message)
        }
    }

    // MARK: - Main-actor conveniences

    @MainActor static var language: AppLanguage { L10n.shared.language }
    @MainActor static func performing(_ action: VoiceAction) -> String { performing(action, in: language) }
    @MainActor static func performed(_ action: VoiceAction) -> String { performed(action, in: language) }
    @MainActor static func failed(_ action: VoiceAction) -> String { failed(action, in: language) }
    @MainActor static func confirmPrompt(_ risk: RiskKind) -> String { confirmPrompt(risk, in: language) }

    // MARK: - Building

    private static func phrase(_ action: VoiceAction, _ verbs: Verbs, in language: AppLanguage) -> String {
        switch action {
        case .launch(let app): fill(verbs.open.text(in: language), app.name)
        case .activate(let name): fill(verbs.switchTo.text(in: language), name)
        case .quit(let name): fill(verbs.quit.text(in: language), name)
        case .press(let element): fill(verbs.press.text(in: language), quoted(element.label.isEmpty ? element.role : element.label))
        case .fill(_, let text), .type(let text): fill(verbs.type.text(in: language), quoted(text))
        case .key(let key): fill(verbs.press.text(in: language), symbol(key))
        }
    }

    private static func quoted(_ text: String) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ")
        let short = flat.count > 30 ? String(flat.prefix(29)) + "…" : flat
        return "“\(short)”"
    }

    private static func symbol(_ key: VoiceKey) -> String {
        switch key {
        case .returnKey: "⏎"
        case .tab: "⇥"
        case .escape: "Esc"
        case .down: "↓"
        case .up: "↑"
        case .addressBar: "⌘L"
        case .find: "⌘F"
        case .newTab: "⌘T"
        }
    }

    private static func fill(_ format: String, _ value: String) -> String {
        format.replacingOccurrences(of: "%@", with: value)
    }

    private struct Verbs {
        var open, switchTo, quit, press, type: L10nKey

        static let performing = Verbs(open: .voiceOpening, switchTo: .voiceSwitching, quit: .voiceQuitting, press: .voicePressing, type: .voiceTyping)
        static let performed = Verbs(open: .voiceOpened, switchTo: .voiceSwitched, quit: .voiceQuitted, press: .voicePressed, type: .voiceTyped)
    }
}

extension VoiceRunOutcome {
    func summaryLine(in language: AppLanguage) -> String {
        VoiceText.summaryLine(self, in: language)
    }

    /// The capsule's last line in the interface language.
    @MainActor var summaryLine: String { summaryLine(in: VoiceText.language) }
}
