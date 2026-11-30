import Foundation

/// Dates and text as Google Calendar writes them. Kept apart from the
/// client so the other providers' clients can share them later.
enum GoogleCalendarFormats {
    // MARK: Dates

    /// An RFC 3339 timestamp with an offset ("2026-12-01T10:00:00+03:00",
    /// "…T07:00:00.000Z").
    static func instant(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }

    /// `date` as RFC 3339 in `timeZone`: "Z" for UTC, else its offset.
    static func rfc3339(_ date: Date, in timeZone: TimeZone = .gmt) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = timeZone
        return formatter.string(from: date)
    }

    /// "yyyy-mm-dd" as the midnight that day starts with in `timeZone`.
    static func midnight(of day: String, in timeZone: TimeZone) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar(in: timeZone).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// The day `date` falls on in `timeZone`, moved by `days`, as
    /// "yyyy-mm-dd".
    static func day(of date: Date, in timeZone: TimeZone, adding days: Int = 0) -> String {
        let calendar = calendar(in: timeZone)
        let moved = calendar.date(byAdding: .day, value: days, to: date) ?? date
        let parts = calendar.dateComponents([.year, .month, .day], from: moved)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private static func calendar(in timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    // MARK: Text

    /// Google's web editor stores descriptions as HTML; the rest of Pocket
    /// shows plain text. Text without tags comes back as it is.
    static func plainText(_ text: String) -> String {
        guard text.range(of: "<[a-zA-Z/][^>]*>", options: .regularExpression) != nil else { return text }
        var plain = text.replacingOccurrences(
            of: "<br\\s*/?>|</p>|</div>|</li>", with: "\n", options: [.regularExpression, .caseInsensitive]
        )
        plain = plain.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
        // `&amp;` last, so "&amp;lt;" stays "&lt;".
        let entities = [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")]
        for (entity, character) in entities {
            plain = plain.replacingOccurrences(of: entity, with: character)
        }
        return plain.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The first web link in the texts, searched in their order.
    static func firstLink(in texts: [String?]) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        else { return nil }
        for case let text? in texts {
            let range = NSRange(text.startIndex..., in: text)
            for match in detector.matches(in: text, range: range) {
                if let url = match.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") { return url }
            }
        }
        return nil
    }
}
