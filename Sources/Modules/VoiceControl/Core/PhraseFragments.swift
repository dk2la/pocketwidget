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
}

/// Cuts a command into the text pieces Jev may pick as "what to type".
/// Jev never writes text; it only chooses one of these.
enum PhraseFragments {
    static let defaultLimit = 120
    /// Longest general word span offered (clause tails can be longer).
    private static let maxSpanWords = 8

    /// Most likely first: text after a colon, text after a cue word
    /// ("write", "напиши ей", …), whole clauses, clause tails, short spans
    /// from the end, then longer spans. Deduplicated, edges trimmed,
    /// casing and inner punctuation kept.
    static func candidates(from phrase: String, limit: Int = defaultLimit) -> [String] {
        let text = VoicePhrase.clean(phrase)
        guard !text.isEmpty else { return [] }
        var out = Candidates(limit: limit)

        for index in text.indices where text[index] == ":" || text[index] == "：" {
            out.add(text[text.index(after: index)...])
        }
        addCueCandidates(text, to: &out)

        let clauses = clauses(of: text)
        if clauses.count > 1 {
            for clause in clauses.reversed() { out.add(clause) }
        }
        let words = clauses.map(words(of:))
        // Clause tails: "I'll be there at five", "be there at five", …
        for clauseWords in words.reversed() {
            for start in clauseWords.indices {
                out.add(span(clauseWords, start, clauseWords.count - 1))
            }
        }
        // Short spans (names), from the end of the phrase backwards.
        for clauseWords in words.reversed() {
            for end in clauseWords.indices.reversed() {
                for length in 1...3 where end - length + 1 >= 0 {
                    out.add(span(clauseWords, end - length + 1, end))
                }
            }
        }
        for length in stride(from: maxSpanWords, through: 4, by: -1) {
            for clauseWords in words.reversed() where clauseWords.count >= length {
                for start in 0...(clauseWords.count - length) {
                    out.add(span(clauseWords, start, start + length - 1))
                }
            }
        }
        return out.items
    }

    // MARK: - Cues

    /// Verbs after which the text to type follows. Longest first so
    /// "напиши ей" wins over "напиши".
    static let afterCues: [String] = [
        // en
        "write to", "write her", "write him", "write them", "write", "type in", "type", "say to", "say",
        "tell her", "tell him", "tell them", "tell", "search for", "search", "find", "look for",
        "send her", "send him", "send", "enter", "reply", "message",
        // ru
        "напиши ей", "напиши ему", "напиши им", "напиши", "написать", "скажи ей", "скажи ему", "скажи",
        "найди", "найти", "поиск", "ищи", "введи", "набери", "отправь ей", "отправь ему", "отправь", "ответь",
        // fr
        "écris-lui", "écris", "écrire", "tape", "dis-lui", "dis", "cherche", "recherche", "trouve", "envoie", "saisis",
        // es
        "escríbele", "escribe", "dile", "busca", "buscar", "encuentra", "envía", "envia", "teclea",
        // pt
        "escreva", "escreve", "digite", "diga", "procure", "pesquise", "busque", "envie", "manda",
        // de
        "schreib ihr", "schreib ihm", "schreibe", "schreib", "tippe", "sag ihr", "sag ihm", "sag", "sage",
        "suche nach", "suche", "such", "finde", "sende", "schicke", "gib ein",
        // it
        "scrivile", "scrivigli", "scrivi", "digita", "dille", "digli", "cerca", "trova", "invia",
        // zh
        "告诉她", "告诉他", "输入", "搜索", "查找", "发送", "写", "说", "找",
        // ja
        "検索", "入力",
        // ko
        "검색",
    ].sorted { $0.count > $1.count }

    /// Japanese / Korean put the text before the verb: 「…と送って」, "…라고 보내".
    static let beforeCues: [String] = [
        "と送って", "と書いて", "と入力", "と言って", "を検索", "を入力", "で検索",
        "라고 보내", "라고 써", "라고 입력", "이라고", "라고", "을 검색", "를 검색", "검색해",
    ].sorted { $0.count > $1.count }

    private static func addCueCandidates(_ text: String, to out: inout Candidates) {
        for cue in afterCues {
            for range in occurrences(of: cue, in: text) {
                out.add(text[range.upperBound...])
            }
        }
        for cue in beforeCues {
            for range in occurrences(of: cue, in: text) {
                let head = text[..<range.lowerBound]
                let start = head.lastIndex(where: isClauseSeparator).map { head.index(after: $0) } ?? head.startIndex
                out.add(head[start...])
            }
        }
    }

    /// Case-insensitive hits of a cue on word boundaries (no boundary check
    /// for scripts written without spaces).
    private static func occurrences(of cue: String, in text: String) -> [Range<String.Index>] {
        let needsBoundary = cue.unicodeScalars.contains { isSpacedLetter($0) }
        var result: [Range<String.Index>] = []
        var from = text.startIndex
        while let range = text.range(of: cue, options: [.caseInsensitive], range: from..<text.endIndex) {
            from = range.upperBound
            if needsBoundary {
                if range.lowerBound > text.startIndex,
                   isWordCharacter(text[text.index(before: range.lowerBound)]) { continue }
                if range.upperBound < text.endIndex, isWordCharacter(text[range.upperBound]) { continue }
            }
            result.append(range)
        }
        return result
    }

    private static func isSpacedLetter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F, 0x400...0x4FF: true
        default: false
        }
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "'" || character == "’"
    }

    // MARK: - Clauses and words

    private static func isClauseSeparator(_ character: Character) -> Bool {
        ",;:，、；：。！？".contains(character)
    }

    /// Splits on commas, semicolons, colons, and on . ! ? followed by a
    /// space or the end (so "5.30" stays whole).
    private static func clauses(of text: String) -> [Substring] {
        var result: [Substring] = []
        var start = text.startIndex
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(after: index)
            let character = text[index]
            let endsSentence = ".!?".contains(character) && (next == text.endIndex || text[next].isWhitespace)
            if isClauseSeparator(character) || endsSentence {
                result.append(text[start..<index])
                start = next
            }
            index = next
        }
        result.append(text[start...])
        return result.filter { !trimEdges($0).isEmpty }
    }

    private static func words(of clause: Substring) -> [Substring] {
        clause.split(whereSeparator: \.isWhitespace)
    }

    /// Original text from the first word's start to the last word's end.
    private static func span(_ words: [Substring], _ first: Int, _ last: Int) -> Substring {
        words[first].base[words[first].startIndex..<words[last].endIndex]
    }

    private static let edgeTrim: CharacterSet = {
        var set = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        set.remove(charactersIn: "#@")
        return set
    }()

    static func trimEdges<S: StringProtocol>(_ text: S) -> String {
        String(text).trimmingCharacters(in: edgeTrim)
    }

    private struct Candidates {
        let limit: Int
        var items: [String] = []
        var seen: Set<String> = []

        mutating func add<S: StringProtocol>(_ raw: S) {
            guard items.count < limit else { return }
            let text = PhraseFragments.trimEdges(raw)
            guard !text.isEmpty, seen.insert(text).inserted else { return }
            items.append(text)
        }
    }
}
