import Foundation

/// A parsed IMAP value: atoms, strings (quoted or literal), nested lists.
/// `nilValue` is spelled out rather than `none` so it can never collide with
/// `Optional.none` at a `IMAPValue?` return site.
enum IMAPValue: Sendable {
    case atom(String)
    case string(Data)
    case list([IMAPValue])
    case nilValue // NIL

    var text: String? {
        switch self {
        case .atom(let s): s
        case .string(let d): String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1)
        case .list, .nilValue: nil
        }
    }

    /// nil when this is not a list.
    var items: [IMAPValue]? {
        if case .list(let values) = self { return values }
        return nil
    }
}

/// Pure parser over one complete response unit (a line with its `{n}`
/// literals already appended). No I/O — unit-testable against fixtures.
enum IMAPParser {
    // MARK: - Tokenizer / value parser

    /// The value at `index`, which moves past it. nil at a closing paren, at
    /// the end of the line or of the data, and on a malformed literal.
    private static func parseValue(_ data: Data, _ index: inout Data.Index) -> IMAPValue? {
        while index < data.endIndex, data[index] == UInt8(ascii: " ") { index += 1 }
        guard index < data.endIndex else { return nil }
        switch data[index] {
        case UInt8(ascii: "("):
            index += 1
            var items: [IMAPValue] = []
            while let item = parseValue(data, &index) { items.append(item) }
            if index < data.endIndex, data[index] == UInt8(ascii: ")") { index += 1 }
            return .list(items)
        case UInt8(ascii: "\""):
            index += 1
            var bytes = Data()
            while index < data.endIndex, data[index] != UInt8(ascii: "\"") {
                if data[index] == UInt8(ascii: "\\"), index + 1 < data.endIndex { index += 1 }
                bytes.append(data[index])
                index += 1
            }
            index = min(index + 1, data.endIndex)
            return .string(bytes)
        case UInt8(ascii: "{"):
            // Literal: {n}\r\n followed by exactly n raw bytes.
            guard let close = data[index...].firstIndex(of: UInt8(ascii: "}")),
                  let count = Int(String(decoding: data[(index + 1)..<close], as: UTF8.self))
            else { return nil }
            var start = close + 1
            if start < data.endIndex, data[start] == UInt8(ascii: "\r") { start += 1 }
            if start < data.endIndex, data[start] == UInt8(ascii: "\n") { start += 1 }
            index = data.index(start, offsetBy: count, limitedBy: data.endIndex) ?? data.endIndex
            return .string(data[start..<index])
        default:
            // Atom: up to space, paren, or line end. Brackets suspend that —
            // "BODY[HEADER.FIELDS (SUBJECT FROM)]" is one key, not three.
            let start = index
            var brackets = 0
            while index < data.endIndex, brackets > 0 || !" ()\r\n".utf8.contains(data[index]) {
                if data[index] == UInt8(ascii: "[") { brackets += 1 }
                if data[index] == UInt8(ascii: "]") { brackets = max(0, brackets - 1) }
                index += 1
            }
            if index == start { return nil }
            let text = String(decoding: data[start..<index], as: UTF8.self)
            return text.uppercased() == "NIL" ? .nilValue : .atom(text)
        }
    }

    /// Every value after `prefix` (upper case; the server may use any), up
    /// to the end of the line; nil when the unit is some other response.
    private static func values(in unit: Data, after prefix: String) -> [IMAPValue]? {
        guard hasPrefix(prefix, unit) else { return nil }
        var index = unit.startIndex + prefix.utf8.count
        var values: [IMAPValue] = []
        while let value = parseValue(unit, &index) { values.append(value) }
        return values
    }

    private static func hasPrefix(_ prefix: String, _ unit: Data) -> Bool {
        String(decoding: unit.prefix(prefix.utf8.count), as: UTF8.self).uppercased() == prefix
    }

    // MARK: - FETCH extraction

    struct FetchItem {
        var uid: UInt32?
        var flags: [String] = []
        /// As sent; only a message without an envelope date needs it parsed.
        var internalDate: String?
        var envelope: Envelope?
        var textPart: EmailMessage.TextPartInfo?
        /// BODY[…] payloads keyed by the section inside the brackets.
        var bodyPayloads: [String: Data] = [:]
    }

    struct Envelope {
        var date: Date?
        var subject = ""
        var fromName = ""
        var fromAddress = ""
        var replyTo: String?
        var to: [String] = []
        /// Name of the first To address, if the sender supplied one.
        var toName: String?
        var cc: [String] = []
        var messageID: String?
        var inReplyTo: String?
    }

    /// Parses one `* n FETCH (…)` unit. Returns nil for non-FETCH units.
    static func parseFetch(_ unit: Data) -> FetchItem? {
        guard var index = unit.firstIndex(of: UInt8(ascii: "(")),
              String(decoding: unit[..<index], as: UTF8.self).uppercased().contains(" FETCH"),
              var pairs = parseValue(unit, &index)?.items?[...]
        else { return nil }

        var item = FetchItem()
        while let first = pairs.popFirst(), !pairs.isEmpty {
            guard case .atom(let rawKey) = first else { continue }
            let key = rawKey.uppercased()
            let payload = pairs.removeFirst()
            switch key {
            case "UID":
                item.uid = payload.text.flatMap(UInt32.init)
            case "FLAGS":
                item.flags = payload.items?.compactMap(\.text) ?? []
            case "INTERNALDATE":
                item.internalDate = payload.text
            case "ENVELOPE":
                item.envelope = parseEnvelope(payload)
            case "BODYSTRUCTURE", "BODY":
                if payload.items != nil { item.textPart = findTextPart(payload) }
            default:
                // BODY[…] payloads: the section lives inside the brackets.
                if key.hasPrefix("BODY["), let close = key.lastIndex(of: "]"), case .string(let data) = payload {
                    item.bodyPayloads[String(key[..<close].dropFirst("BODY[".count))] = data
                }
            }
        }
        return item
    }

    private static func decodedText(_ value: IMAPValue) -> String {
        MIMEDecode.decodeEncodedWords(value.text ?? "")
    }

    private static func parseEnvelope(_ value: IMAPValue) -> Envelope? {
        guard let fields = value.items, fields.count >= 10 else { return nil }
        // (date subject from sender reply-to to cc bcc in-reply-to message-id)
        var envelope = Envelope()
        envelope.date = fields[0].text.flatMap(MIMEDecode.parseDate)
        envelope.subject = decodedText(fields[1])
        if let first = fields[2].items?.first?.items, first.count >= 4 {
            // address = (name adl mailbox host)
            let mailbox = first[2].text ?? ""
            let host = first[3].text ?? ""
            envelope.fromAddress = host.isEmpty ? mailbox : "\(mailbox)@\(host)"
            let name = decodedText(first[0])
            envelope.fromName = name.isEmpty ? envelope.fromAddress : name
        }
        let to = deliverable(in: fields[5])
        envelope.replyTo = deliverable(in: fields[4]).first?.address
        envelope.to = to.map(\.address)
        envelope.toName = to.first?.name
        envelope.cc = deliverable(in: fields[6]).map(\.address)
        envelope.inReplyTo = fields[8].text
        envelope.messageID = fields[9].text
        return envelope
    }

    /// The entries of an envelope address list as plain "mailbox@host", with
    /// the display name where the sender gave one. Group markers (RFC 3501:
    /// a NIL host) carry no deliverable address and are dropped; so is a NIL
    /// list.
    private static func deliverable(in value: IMAPValue) -> [(name: String?, address: String)] {
        (value.items ?? []).compactMap { entry in
            guard let parts = entry.items, parts.count >= 4,
                  let mailbox = parts[2].text, !mailbox.isEmpty,
                  let host = parts[3].text, !host.isEmpty
            else { return nil }
            let name = decodedText(parts[0]).trimmingCharacters(in: .whitespaces)
            return (name.isEmpty ? nil : name, "\(mailbox)@\(host)")
        }
    }

    /// Picks the part to show. HTML wins over the plain alternative: the
    /// widget renders HTML properly, and senders' auto-generated plain-text
    /// alternatives are routinely garbage (stripped tags with the CSS and
    /// entities left in). Plain is the fallback for plain-only mail.
    private static func findTextPart(_ structure: IMAPValue) -> EmailMessage.TextPartInfo? {
        let found = textParts(in: structure, path: [])
        return found.first { $0.isHTML } ?? found.first
    }

    /// Walks a BODYSTRUCTURE, tracking the IMAP section path ("1", "1.2", …).
    /// A non-multipart message is section "1".
    private static func textParts(in value: IMAPValue, path: [Int]) -> [EmailMessage.TextPartInfo] {
        guard let items = value.items, items.count >= 2 else { return [] }
        if items[0].items != nil {
            // Multipart: child parts first, then the subtype atom.
            return items.prefix { $0.items != nil }.enumerated().flatMap { offset, child in
                textParts(in: child, path: path + [offset + 1])
            }
        }
        guard let type = items[0].text?.uppercased(), let subtype = items[1].text?.uppercased() else { return [] }

        // An embedded message: its parts are numbered under this one.
        if type == "MESSAGE", subtype == "RFC822", items.count >= 9 {
            let isMultipart = items[8].items?.first?.items != nil
            return textParts(in: items[8], path: isMultipart ? path : path + [1])
        }

        // Leaf: ("TEXT" "PLAIN" ("CHARSET" "UTF-8" …) id desc encoding size lines md5 disposition …)
        guard type == "TEXT", subtype == "PLAIN" || subtype == "HTML", items.count >= 7 else { return [] }
        if items.count >= 10, items[9].items?.first?.text?.uppercased() == "ATTACHMENT" {
            return [] // a .txt/.html file riding along, not the message body
        }
        let params = items[2].items ?? []
        let charset = stride(from: 0, to: params.count - 1, by: 2).first { params[$0].text?.uppercased() == "CHARSET" }
        return [EmailMessage.TextPartInfo(
            section: path.isEmpty ? "1" : path.map(String.init).joined(separator: "."),
            encoding: items[5].text ?? "7bit",
            charset: charset.flatMap { params[$0 + 1].text } ?? "utf-8",
            isHTML: subtype == "HTML"
        )]
    }

    // MARK: - Other responses

    /// "* SEARCH 4 8 15" → [4, 8, 15]
    static func parseSearch(_ unit: Data) -> [UInt32]? {
        guard hasPrefix("* SEARCH", unit) else { return nil }
        // Split on the CRLF too: it would otherwise swallow the last UID.
        return unit.split { $0 <= UInt8(ascii: " ") }.dropFirst(2).compactMap { UInt32(String(decoding: $0, as: UTF8.self)) }
    }

    /// `* STATUS "INBOX" (UNSEEN 18811)` → 18811
    static func parseStatusUnseen(_ unit: Data) -> Int? {
        // The parenthesised list is name/value pairs: (MESSAGES 9 UNSEEN 3).
        guard let items = values(in: unit, after: "* STATUS ")?.compactMap(\.items).last,
              let name = items.firstIndex(where: { $0.text?.uppercased() == "UNSEEN" }), name + 1 < items.count
        else { return nil }
        return items[name + 1].text.flatMap { Int($0) }
    }

    /// One `* LIST (\attrs) "delim" name` (or Gmail's `* XLIST`) entry.
    struct ListEntry {
        /// Attributes as sent, backslash included: `\HasNoChildren`, `\Junk`.
        var attributes: [String]
        var name: String

        func has(_ attribute: String) -> Bool {
            attributes.contains { $0.caseInsensitiveCompare(attribute) == .orderedSame }
        }
    }

    /// Parses one LIST/XLIST unit. The name may be an atom (`INBOX`), a
    /// quoted string (`"Sent Messages"`) or a literal. Returns nil for
    /// anything else.
    static func parseList(_ unit: Data) -> ListEntry? {
        guard let values = values(in: unit, after: "* LIST ") ?? values(in: unit, after: "* XLIST "),
              values.count >= 3, let attributes = values[0].items, let name = values[2].text
        else { return nil }
        return ListEntry(attributes: attributes.compactMap(\.text), name: name)
    }

    /// "* 231 EXISTS" → 231
    static func parseExists(_ unit: Data) -> Int? {
        guard let values = values(in: unit, after: "* "), values.count >= 2,
              values[1].text?.uppercased().hasPrefix("EXISTS") == true
        else { return nil }
        return values[0].text.flatMap { Int($0) }
    }
}
