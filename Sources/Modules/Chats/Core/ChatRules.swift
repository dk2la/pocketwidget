import Foundation

/// Whether one web page stays in memory. A page costs hundreds of MB (a
/// signed-in WhatsApp passes 1 GB), so only the one on screen stays alive.
/// Another account, or another messenger, takes its place at once. When the
/// panel closes over it, it gets a short grace so reopening the panel does
/// not reload the messenger. Notifications in the background keep it loaded
/// regardless.
struct WebClientLifecycle: Hashable {
    static let closedPanelGrace: TimeInterval = 2 * 60

    var isOnScreen: Bool
    /// The module still shows this page; only the panel is closed.
    var isSelected: Bool
    /// Last time the page was on screen; nil when it never was this launch.
    var lastShown: Date?
    var backgroundNotifications: Bool

    func keepsLoaded(now: Date) -> Bool {
        if isOnScreen || backgroundNotifications { return true }
        guard isSelected, let lastShown else { return false }
        return now.timeIntervalSince(lastShown) < Self.closedPanelGrace
    }
}

/// What a notification the page raised says on the widget's pill.
enum ChatNotificationText {
    static let previewLength = 80

    /// The start of the body on one line.
    static func preview(_ body: String) -> String {
        let text = body
            .components(separatedBy: .newlines)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        guard text.count > previewLength else { return text }
        return String(text.prefix(previewLength)).trimmingCharacters(in: .whitespaces) + "…"
    }
}
