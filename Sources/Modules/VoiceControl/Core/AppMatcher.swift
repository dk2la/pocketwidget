import Foundation

/// An app the phrase seems to name: installed, running, or both.
struct AppMatch: Equatable, Sendable {
    var name: String
    /// Set when the app is installed (can be launched).
    var app: LaunchableApp?
    var isRunning: Bool
}

/// Finds the few apps a phrase names, so only those become launch /
/// switch / quit options. Matches word spans of the phrase against app
/// names in Latin script: Cyrillic is transliterated ("телеграм" →
/// "telegram"), with a few spoken nicknames ("хром" → "chrome").
enum AppMatcher {
    static func matches(
        phrase: String,
        installed: [LaunchableApp],
        running: [String],
        limit: Int = 6
    ) -> [AppMatch] {
        let words = phrase
            .split { !($0.isLetter || $0.isNumber) }
            .map { normalize(String($0)) }
            .filter { !$0.isEmpty }
        guard !words.isEmpty else { return [] }

        var byName: [String: (match: AppMatch, score: Double)] = [:]
        func consider(_ name: String, app: LaunchableApp?, isRunning: Bool) {
            let key = name.lowercased()
            if var existing = byName[key] {
                existing.match.isRunning = existing.match.isRunning || isRunning
                existing.match.app = existing.match.app ?? app
                byName[key] = existing
                return
            }
            let score = self.score(name: name, words: words)
            guard score > 0 else { return }
            byName[key] = (AppMatch(name: name, app: app, isRunning: isRunning), score)
        }
        let runningKeys = Set(running.map { $0.lowercased() })
        for name in running { consider(name, app: nil, isRunning: true) }
        for app in installed { consider(app.name, app: app, isRunning: runningKeys.contains(app.name.lowercased())) }

        return byName.values
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                if lhs.match.isRunning != rhs.match.isRunning { return lhs.match.isRunning }
                return lhs.match.name < rhs.match.name
            }
            .prefix(limit)
            .map(\.match)
    }

    /// 0 = no match. 1 = a span spells the whole name; partial-word hits
    /// ("chrome" for "Google Chrome") score lower.
    private static func score(name: String, words: [String]) -> Double {
        let nameWords = name.split { !($0.isLetter || $0.isNumber) }.map { normalize(String($0)) }.filter { !$0.isEmpty }
        let whole = nameWords.joined()
        guard !whole.isEmpty else { return 0 }
        let maxSpan = min(4, nameWords.count + 1)
        var best = 0.0
        for start in words.indices {
            for length in 1...maxSpan where start + length <= words.count {
                let span = words[start..<(start + length)].joined()
                best = max(best, similarity(span, whole))
                if nameWords.count > 1 {
                    for word in nameWords where word.count >= 4 {
                        best = max(best, similarity(span, word) * 0.8)
                    }
                }
            }
        }
        return best
    }

    /// 1 for equal; close for a typo or inflection on longer words; else 0.
    private static func similarity(_ lhs: String, _ rhs: String) -> Double {
        if lhs == rhs { return 1 }
        let length = max(lhs.count, rhs.count)
        guard min(lhs.count, rhs.count) >= 5 else { return 0 }
        let allowed = length >= 8 ? 2 : 1
        let distance = editDistance(Array(lhs), Array(rhs))
        guard distance <= allowed else { return 0 }
        return 1 - Double(distance) / Double(length)
    }

    private static func editDistance(_ lhs: [Character], _ rhs: [Character]) -> Int {
        var previous = Array(0...rhs.count)
        for (i, left) in lhs.enumerated() {
            var current = [i + 1]
            for (j, right) in rhs.enumerated() {
                current.append(min(previous[j + 1] + 1, current[j] + 1, previous[j] + (left == right ? 0 : 1)))
            }
            previous = current
        }
        return previous[rhs.count]
    }

    // MARK: - Normalizing

    /// Spoken Russian names that plain transliteration misses.
    static let nicknames: [String: String] = [
        "хром": "chrome", "хрома": "chrome", "ворд": "word", "эксель": "excel", "зум": "zoom",
        "слак": "slack", "финдер": "finder", "нотион": "notion", "ноушн": "notion", "спотифай": "spotify",
        "телега": "telegram", "ватсап": "whatsapp", "вотсап": "whatsapp", "вацап": "whatsapp",
        "дискорд": "discord", "фигма": "figma", "заметки": "notes", "почта": "mail", "музыка": "music",
        "календарь": "calendar", "настройки": "settings", "терминал": "terminal", "фото": "photos",
        "сообщения": "messages", "вскод": "vscode", "иксайт": "xcode", "икскод": "xcode",
    ]

    private static let cyrillicToLatin: [Character: String] = [
        "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ё": "e", "ж": "zh", "з": "z",
        "и": "i", "й": "y", "к": "k", "л": "l", "м": "m", "н": "n", "о": "o", "п": "p", "р": "r",
        "с": "s", "т": "t", "у": "u", "ф": "f", "х": "kh", "ц": "ts", "ч": "ch", "ш": "sh", "щ": "sch",
        "ъ": "", "ы": "y", "ь": "", "э": "e", "ю": "yu", "я": "ya",
    ]

    /// Lowercased, diacritics folded, Cyrillic transliterated, only letters
    /// and digits left.
    static func normalize(_ word: String) -> String {
        let lower = word.lowercased()
        if let nickname = nicknames[lower] { return nickname }
        let folded = lower.folding(options: [.diacriticInsensitive], locale: nil)
        var out = ""
        for character in folded {
            if let latin = cyrillicToLatin[character] {
                out += latin
            } else if character.isLetter || character.isNumber {
                out.append(character)
            }
        }
        return out
    }
}
