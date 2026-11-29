import Foundation

/// Most web clients show their unread count in the page title — "(3)
/// WhatsApp", "(2) * Town Square - Acme Mattermost", "general (Channel) -
/// Acme - 3 new items - Slack" — which Pocket reads without touching the
/// page's contents.
enum WebClientTitle {
    /// The unread count `messenger`'s page shows in `title`; nil for
    /// Telegram, whose title only blinks "3 notifications" while blurred —
    /// its count comes from `navigator.setAppBadge` (`WebClientBridge`).
    static func unreadCount(in title: String?, messenger: Messenger) -> Int? {
        switch messenger {
        case .whatsapp, .mattermost: unreadCount(in: title)
        case .slack: slackCount(in: title)
        case .telegram: nil
        }
    }

    /// Slack counts mentions and direct messages as "N new item(s)";
    /// plain unread channels are not in the title.
    static func slackCount(in title: String?) -> Int {
        guard let title,
              let match = title.range(of: #"(\d+) new items?\b"#, options: .regularExpression)
        else { return 0 }
        let digits = title[match].prefix { $0.isASCII && $0.isNumber }
        return Int(digits) ?? 0
    }

    /// The number in the leading brackets; 0 when there is none (a plain
    /// "WhatsApp", a missing title, anything that is not a count).
    static func unreadCount(in title: String?) -> Int {
        guard let title else { return 0 }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("("), let close = trimmed.firstIndex(of: ")") else { return 0 }
        var digits = trimmed[trimmed.index(after: trimmed.startIndex)..<close]
        // "99+" is a cap, not a different number.
        if digits.hasSuffix("+") { digits = digits.dropLast() }
        let separators: Set<Character> = [",", ".", " ", "\u{202F}", "\u{00A0}"]
        let cleaned = digits.filter { !separators.contains($0) }
        guard !cleaned.isEmpty, cleaned.allSatisfy({ $0.isASCII && $0.isNumber }) else { return 0 }
        return Int(cleaned) ?? 0
    }
}
