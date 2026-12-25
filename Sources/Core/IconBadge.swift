import Foundation

/// A live indicator on a strip icon: the Timer icon carries the remaining
/// time while the countdown runs, the Music icon a pulse while a track plays.
/// Time stays in seconds here;
/// the view formats it like the Timer module does.
enum IconBadge: Equatable {
    case timer(remaining: TimeInterval)
    case musicPlaying

    /// Only a running timer (`timerRemaining`, nil otherwise) and playing
    /// music are live; there is no setting for it.
    static func badge(
        for module: ModuleTab, timerRemaining: TimeInterval?, isPlaying: Bool
    ) -> IconBadge? {
        switch module {
        case .timer: timerRemaining.map { .timer(remaining: $0) }
        case .media: isPlaying ? .musicPlaying : nil
        default: nil
        }
    }
}

/// The red dot on a strip icon: the module holds something unread. Email
/// and Chats have one; a count lives in the module's own header.
enum UnreadDot {
    static func shows(for module: ModuleTab, emailUnread: Int, chatsUnread: Int) -> Bool {
        switch module {
        case .email: emailUnread > 0
        case .chats: chatsUnread > 0
        default: false
        }
    }
}
