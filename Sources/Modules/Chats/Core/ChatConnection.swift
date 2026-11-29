import Foundation

/// Live state of one account's page.
enum ChatConnectionState: Hashable, Sendable {
    case offline
    case connecting
    case online
    /// The load failed; the connection retries on its own.
    case failed(String)
}

/// Pushed by a connection whenever its page reports something.
enum ChatEvent: Sendable {
    case stateChanged(ChatConnectionState)
    /// The unread total the page shows (its title, or Telegram's app badge).
    case unreadTotalChanged(Int)
    /// The page raised a notification.
    case webNotification(title: String, body: String)
}

/// One account's web page. `ChatsService` owns one per loaded account and
/// drives its lifecycle; in the app it is `WebClientConnection` (whose view
/// also reaches it for the page and "Try again"), in tests a fake.
///
/// Events go through `onEvent`, which the service sets before `connect()`.
@MainActor
protocol ChatConnection: AnyObject {
    var account: ChatAccount { get }
    var onEvent: ((ChatEvent) -> Void)? { get set }

    /// Loads the page. Returns once the load started; progress arrives as
    /// `.stateChanged`.
    func connect() async
    /// Frees the page and keeps the session for the next `connect()`.
    func disconnect()
    /// Frees the page and erases the account's session from this Mac.
    func signOut() async
}
