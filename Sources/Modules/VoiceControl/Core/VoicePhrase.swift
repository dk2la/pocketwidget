import Foundation

extension VoicePhrase {
    /// The phrase the command loop runs: `clean` trimmed of edge
    /// whitespace and punctuation; nil when nothing is left.
    static func command(from transcript: String) -> String? {
        let separators = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        let command = clean(transcript).trimmingCharacters(in: separators)
        return command.isEmpty ? nil : command
    }
}
