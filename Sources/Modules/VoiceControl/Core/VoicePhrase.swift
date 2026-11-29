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
}
