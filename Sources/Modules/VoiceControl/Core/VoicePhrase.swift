import Foundation

/// The spoken command, tidied for the engine.
enum VoicePhrase {
    private static let wakeWord = try? NSRegularExpression(
        pattern: #"^\s*(pocket|покет)(?![\p{L}\p{N}])[\s\p{P}]*"#,
        options: [.caseInsensitive]
    )

    /// Drops a leading "Pocket"/"Покет" (any case, with the punctuation
    /// after it) and trims whitespace.
    static func clean(_ phrase: String) -> String {
        var text = phrase
        if let wakeWord,
           let match = wakeWord.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let range = Range(match.range, in: text) {
            text.removeSubrange(range)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The phrase the command loop runs: `clean` trimmed of edge
    /// whitespace and punctuation; nil when nothing is left.
    static func command(from transcript: String) -> String? {
        let separators = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        let command = clean(transcript).trimmingCharacters(in: separators)
        return command.isEmpty ? nil : command
    }

    private static let partSeparator = try? NSRegularExpression(
        pattern: #"[,;，、；]|[.!?](?=\s)|(?<![\p{L}\p{N}])(?:and then|and|then|и потом|и затем|потом|затем|и)(?![\p{L}\p{N}])"#,
        options: [.caseInsensitive]
    )

    /// The command's parts in order, split on commas, semicolons, sentence
    /// ends and "and" / "then" / "и" / "потом" / "затем"; edges trimmed,
    /// empty and repeated parts dropped. For telling where a command got stuck.
    static func parts(of command: String) -> [String] {
        guard let partSeparator else { return [command] }
        var parts: [String] = []
        var start = command.startIndex
        func add(_ upper: String.Index) {
            let part = PhraseFragments.trimEdges(command[start..<upper])
            if !part.isEmpty, !parts.contains(part) { parts.append(part) }
        }
        for match in partSeparator.matches(in: command, range: NSRange(command.startIndex..., in: command)) {
            guard let range = Range(match.range, in: command) else { continue }
            add(range.lowerBound)
            start = range.upperBound
        }
        add(command.endIndex)
        return parts
    }
}
