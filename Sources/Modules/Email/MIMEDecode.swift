import Foundation

/// Pure MIME/RFC822 decoding helpers: encoded-word headers, transfer
/// encodings, charsets, dates, header blocks. No I/O — unit-testable.
enum MIMEDecode {
    // MARK: - Charsets

    private static func encoding(forCharset name: String) -> String.Encoding {
        let normalized = name.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
        // Senders label UTF-8 as ASCII; ASCII itself reads the same either way.
        if normalized == "us-ascii" || normalized == "ascii" { return .utf8 }
        // Core Foundation's IANA table knows far more charsets (ISO-8859-5,
        // KOI8-R/U, GBK, Shift_JIS, EUC-KR, …) than String.Encoding exposes
        // as named cases. Names it does not recognise fall back to UTF-8
        // (then Latin-1 in `string`).
        let cfEncoding = CFStringConvertIANACharSetNameToEncoding(normalized as CFString)
        guard cfEncoding != kCFStringEncodingInvalidId else { return .utf8 }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEncoding))
    }

    private static func string(from data: Data, charset: String) -> String {
        // Fallback chain: UTF-8 → Latin-1 (never fails).
        String(data: data, encoding: encoding(forCharset: charset))
            ?? String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? ""
    }

    // MARK: - Transfer encodings

    /// Byte-level quoted-printable: "=XX" escapes and "=\r\n" soft breaks.
    /// Works on bytes so the charset decision stays with the caller.
    private static func decodeQuotedPrintable(_ raw: Data) -> Data {
        let bytes = [UInt8](raw)
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            let next = index + 1 < bytes.count ? bytes[index + 1] : nil
            index += 1
            guard byte == UInt8(ascii: "="), let next else { out.append(byte); continue }
            if next == 10 || next == 13 { // soft break "=\r\n" (or a lone "=\r", "=\n")
                index += 1
                if next == 13, index < bytes.count, bytes[index] == 10 { index += 1 }
            } else if index + 1 < bytes.count, let high = hexValue(next), let low = hexValue(bytes[index + 1]) {
                out.append(high << 4 | low)
                index += 2
            } else {
                out.append(byte) // stray "=" — keep it verbatim
            }
        }
        return Data(out)
    }

    private static func hexValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): byte - UInt8(ascii: "0")
        case UInt8(ascii: "A")...UInt8(ascii: "F"), UInt8(ascii: "a")...UInt8(ascii: "f"): byte & 0x0F + 9
        default: nil
        }
    }

    /// Decodes a body payload according to its Content-Transfer-Encoding.
    static func decodeBody(_ raw: Data, encoding: String, charset: String) -> String {
        let data = switch encoding.lowercased().trimmingCharacters(in: .whitespaces) {
        case "base64": Data(base64Encoded: raw, options: .ignoreUnknownCharacters) ?? raw
        case "quoted-printable": decodeQuotedPrintable(raw)
        default: raw
        }
        return string(from: data, charset: charset)
    }

    // MARK: - RFC 2047 encoded words

    /// Decodes "=?charset?B|Q?payload?=" runs; whitespace between two
    /// adjacent encoded words is dropped per spec.
    static func decodeEncodedWords(_ header: String) -> String {
        var result = ""
        var rest = Substring(header)
        var lastWasEncoded = false
        while let start = rest.range(of: "=?") {
            let before = rest[..<start.lowerBound]
            // Whitespace between adjacent encoded words disappears.
            if !(lastWasEncoded && before.allSatisfy(\.isWhitespace)) {
                result += before
            }
            rest = rest[start.upperBound...]
            // charset?B|Q?payload?=
            let fields = rest.split(separator: "?", maxSplits: 2, omittingEmptySubsequences: false)
            if fields.count == 3, fields[1].count == 1, let close = fields[2].range(of: "?=") {
                result += decodeWord(fields[2][..<close.lowerBound], kind: fields[1].lowercased(), charset: String(fields[0]))
                rest = rest[close.upperBound...]
                lastWasEncoded = true
            } else {
                // A malformed word is passed through verbatim exactly once:
                // emit the "=?" and resume scanning right after it, so what
                // follows lands in `result` as ordinary text next round.
                result += "=?"
                lastWasEncoded = false
            }
        }
        return result + rest
    }

    private static func decodeWord(_ payload: Substring, kind: String, charset: String) -> String {
        switch kind {
        case "b":
            // Some senders drop the trailing "=" padding inside encoded words;
            // Foundation refuses those, so pad back up to a multiple of four.
            var padded = payload.filter { !$0.isWhitespace }
            padded += String(repeating: "=", count: (4 - padded.count % 4) % 4)
            guard let data = Data(base64Encoded: padded, options: .ignoreUnknownCharacters) else { return String(payload) }
            return string(from: data, charset: charset)
        case "q":
            // Q-encoding: underscore is space. Latin-1 keeps every scalar
            // below 256 as one byte, so the charset decode sees the
            // original octets.
            let text = payload.replacingOccurrences(of: "_", with: " ")
            return string(from: decodeQuotedPrintable(text.data(using: .isoLatin1) ?? Data(text.utf8)), charset: charset)
        default:
            return String(payload)
        }
    }

    // MARK: - Header blocks

    /// Splits a raw RFC 5322 header block into unfolded lowercased-name →
    /// value pairs. The first occurrence of a name wins.
    static func parseHeaders(_ raw: Data) -> [String: String] {
        var fields: [(name: String, value: String)] = []
        for rawLine in (String(data: raw, encoding: .isoLatin1) ?? "").components(separatedBy: "\n") {
            let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
            if line.isEmpty { break } // end of the header block
            if line.first == " " || line.first == "\t" {
                guard !fields.isEmpty else { continue }
                fields[fields.count - 1].value += " " + line.trimmingCharacters(in: .whitespaces) // folded continuation
            } else {
                // A line without a colon still takes its own continuations.
                let colon = line.firstIndex(of: ":") ?? line.startIndex
                fields.append((line[..<colon].lowercased().trimmingCharacters(in: .whitespaces), String(line[colon...].dropFirst())))
            }
        }
        return Dictionary(fields.map { ($0.name, $0.value) }, uniquingKeysWith: { first, _ in first })
            .mapValues { decodeEncodedWords($0.trimmingCharacters(in: .whitespaces)) }
    }

    /// Reads a parameter off a structured header value, e.g. the "utf-8" of
    /// `text/plain; charset="utf-8"`.
    static func parameter(_ name: String, in headerValue: String) -> String? {
        for piece in headerValue.split(separator: ";").dropFirst() {
            let trimmed = piece.trimmingCharacters(in: .whitespaces)
            guard let equals = trimmed.firstIndex(of: "="), trimmed[..<equals].lowercased() == name else { continue }
            return trimmed[equals...].dropFirst().trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
        }
        return nil
    }

    /// The bare type of a Content-Type value: "text/plain; charset=x" → "text/plain".
    static func mediaType(of headerValue: String) -> String {
        (headerValue.split(separator: ";").first.map(String.init) ?? headerValue)
            .trimmingCharacters(in: .whitespaces)
            .lowercased()
    }

    // MARK: - Raw body → readable text

    /// A cheap sniff for HTML shipped under a text/plain label — senders
    /// mislabel constantly, and showing tag soup to the user is worse than
    /// an occasional false positive on someone literally mailing markup.
    static func looksLikeHTML(_ text: String) -> Bool {
        let head = text.prefix(512).lowercased()
        if ["<html", "<!doctype html", "<body"].contains(where: head.contains) { return true }
        // Several structural tags in the head of the text is markup, not
        // someone quoting a single tag in prose.
        return ["<div", "<table", "<p>", "<p ", "<br", "<td", "<span"].filter { head.contains($0) }.count >= 2
    }

    /// Extracts readable text from a raw MIME body, walking multipart
    /// containers; empty when there is none. Used as the fallback when
    /// BODYSTRUCTURE gave us no usable text part. The chosen part's HTML
    /// source rides along with its flattened text.
    static func extractReadable(rawBody: Data, contentType: String, transferEncoding: String) -> MessageBody {
        let type = mediaType(of: contentType)
        if type.hasPrefix("multipart/") {
            guard let boundary = parameter("boundary", in: contentType) else { return MessageBody() }
            // HTML first — see IMAPParser.findTextPart for why the plain
            // alternative is the fallback, not the preference.
            var plainFallback = MessageBody()
            for part in splitParts(rawBody, boundary: boundary) {
                let (headerData, bodyData) = splitHeaderAndBody(part)
                let headers = parseHeaders(headerData)
                let found = extractReadable(
                    rawBody: bodyData,
                    contentType: headers["content-type"] ?? "text/plain",
                    transferEncoding: headers["content-transfer-encoding"] ?? "7bit"
                )
                if found.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
                if found.html != nil { return found }
                if plainFallback.text.isEmpty { plainFallback = found }
            }
            return plainFallback
        }
        guard type.hasPrefix("text/") || type.isEmpty else { return MessageBody() } // skip attachments
        let decoded = decodeBody(rawBody, encoding: transferEncoding, charset: parameter("charset", in: contentType) ?? "utf-8")
        if type == "text/html" || looksLikeHTML(decoded) {
            return MessageBody(text: htmlToPlainText(decoded), html: decoded)
        }
        return MessageBody(text: decoded)
    }

    /// Splits a multipart body on its "--boundary" delimiters. A delimiter
    /// only counts at the start of a line and must be exactly "--boundary",
    /// optionally "--" (closing), then padding and CR/LF or end of data —
    /// so boundary "abc" never matches a nested "--abcd" line. When the body
    /// is truncated before the closing delimiter, the remaining text is
    /// still emitted as the final part.
    static func splitParts(_ data: Data, boundary: String) -> [Data] {
        let delimiter = Data("--\(boundary)".utf8)
        var parts: [Data] = []
        /// Where the part being read begins; nil outside the delimiters.
        var partStart: Data.Index?
        var cursor = data.startIndex
        while let found = data[cursor...].range(of: delimiter) {
            cursor = found.upperBound
            guard found.lowerBound == data.startIndex || data[found.lowerBound - 1] == 10 else { continue }
            var end = cursor
            let closing = data[end...].starts(with: Data("--".utf8))
            if closing { end += 2 }
            while end < data.endIndex, data[end] == 32 || data[end] == 9 { end += 1 } // transport padding
            guard end == data.endIndex || data[end] == 13 || data[end] == 10 else { continue }
            if end < data.endIndex, data[end] == 13 { end += 1 }
            if end < data.endIndex, data[end] == 10 { end += 1 }
            if let partStart {
                var part = data[partStart..<found.lowerBound]
                // Drop the CRLF that belongs to this delimiter line.
                if part.last == 10 { part.removeLast() }
                if part.last == 13 { part.removeLast() }
                parts.append(part)
            }
            partStart = closing ? nil : end
            cursor = end
            if closing { break }
        }
        if let partStart { parts.append(data[partStart...]) }
        return parts.filter { !$0.isEmpty }
    }

    /// Splits one MIME entity into its header block and its body.
    static func splitHeaderAndBody(_ data: Data) -> (Data, Data) {
        guard let blank = data.range(of: Data("\r\n\r\n".utf8)) ?? data.range(of: Data("\n\n".utf8)) else { return (data, Data()) }
        return (data[..<blank.lowerBound], data[blank.upperBound...])
    }

    // MARK: - HTML → text

    private static let entities = [
        "nbsp": "\u{00A0}", "amp": "&", "lt": "<", "gt": ">",
        "quot": "\"", "apos": "'", "mdash": "—",
        "ndash": "–", "hellip": "…", "laquo": "«", "raquo": "»",
        "rsquo": "'", "zwnj": "",
    ]

    /// Flattens HTML mail into readable text: drops script/style, turns block
    /// tags into line breaks, strips the rest, resolves common entities.
    static func htmlToPlainText(_ html: String) -> String {
        func replace(_ pattern: String, in text: String, with replacement: String) -> String {
            text.replacingOccurrences(of: pattern, with: replacement, options: [.regularExpression, .caseInsensitive])
        }
        var text = html
        for tag in ["script", "style", "head", "title"] {
            // The tag name must end here — "<head" must not swallow "<header".
            text = replace("<\(tag)(?![\\p{L}\\p{N}])[\\s\\S]*?</\(tag)>", in: text, with: "")
        }
        text = replace("<br(?: ?/)?>|</(?:p|div|tr|li|h[1-3])>", in: text, with: "\n")
        text = strippingTags(text)
        // Named first: "&amp;#39;" is a quote that was escaped twice.
        text = replacingEntities(in: text) { entities[$0.lowercased()] }
        text = replacingEntities(in: text) { body in
            guard body.first == "#" else { return nil }
            let isHex = body.dropFirst().first?.lowercased() == "x"
            return UInt32(body.dropFirst(isHex ? 2 : 1), radix: isHex ? 16 : 10).flatMap(Unicode.Scalar.init).map { String($0) }
        }

        // Collapse the whitespace HTML source is padded with.
        var lines: [String] = []
        for line in text.components(separatedBy: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.isEmpty, lines.last?.isEmpty ?? true { continue }
            lines.append(line)
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func strippingTags(_ text: String) -> String {
        var stripped = String.UnicodeScalarView()
        var depth = 0
        let scalars = text.unicodeScalars
        for index in scalars.indices {
            let scalar = scalars[index]
            if scalar == "<" {
                // Only "<x", "</x", "<!--" and "<?xml" open a tag; a bare "<"
                // in prose ("a < b") is text and must not swallow what follows.
                let next = scalars[scalars.index(after: index)...].first
                if let next, next.properties.isAlphabetic || "/!?".unicodeScalars.contains(next) {
                    depth += 1
                    continue
                }
            } else if scalar == ">", depth > 0 {
                depth -= 1
                continue
            }
            // A stray ">" in prose stays too.
            if depth == 0 { stripped.append(scalar) }
        }
        return String(stripped)
    }

    /// Replaces every "&body;" that `resolve` knows; the rest stays as it is.
    private static func replacingEntities(in text: String, _ resolve: (Substring) -> String?) -> String {
        var result = ""
        var rest = Substring(text)
        while let start = rest.utf8.firstIndex(of: UInt8(ascii: "&")) {
            result += rest[..<start]
            rest = rest[start...].dropFirst()
            // No entity is longer than this; an "&" in prose has no ";" near.
            if let end = rest.prefix(16).firstIndex(of: ";"), let replacement = resolve(rest[..<end]) {
                result += replacement
                rest = rest[end...].dropFirst()
            } else {
                result += "&"
            }
        }
        return result + rest
    }

    // MARK: - Dates

    /// Shared with MailComposer so the compose and parse sides of the wire
    /// format cannot drift apart.
    static let rfc5322DateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"

    /// Kept: building a formatter costs more than parsing with it, and one
    /// refresh parses a date per message.
    private static let dateParsers = [
        rfc5322DateFormat,
        "dd MMM yyyy HH:mm:ss Z",
        "EEE, dd MMM yyyy HH:mm Z",
        "dd MMM yyyy HH:mm Z",
        "dd-MMM-yyyy HH:mm:ss Z", // IMAP INTERNALDATE
    ].map { format in
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return formatter
    }

    static func parseDate(_ raw: String) -> Date? {
        // Without a trailing "(UTC)"-style comment.
        let text = raw.prefix { $0 != "(" }.trimmingCharacters(in: .whitespaces)
        for parser in dateParsers {
            if let date = parser.date(from: text) { return date }
        }
        return nil
    }
}
