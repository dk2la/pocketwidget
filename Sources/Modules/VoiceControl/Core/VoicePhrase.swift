import Foundation

/// Turns the final transcript into the phrase the command loop runs.
enum VoicePhrase {
    /// How speech recognition writes the app's name in the supported
    /// languages, lowercased.
    private static let names = ["pocket", "покет"]

    /// Trimmed, without a leading "Pocket"; nil when nothing is left.
    static func command(from transcript: String) -> String? {
        let separators = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        var text = transcript.trimmingCharacters(in: separators)
        let lowered = text.lowercased()
        if let name = names.first(where: { lowered.hasPrefix($0) }) {
            let rest = text.dropFirst(name.count)
            // Only the word itself: "Pocketbook" stays.
            if rest.first.map({ $0.isWhitespace || $0.isPunctuation }) ?? true {
                text = String(rest)
            }
        }
        let command = text.trimmingCharacters(in: separators)
        return command.isEmpty ? nil : command
    }
}
