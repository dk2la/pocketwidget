import Foundation

/// Chats in demo mode: the messenger picker. Every messenger is the user's
/// own web page, so there is nothing scripted to show inside one — a promo
/// recording shows the picker instead of anyone's real chats.
///
/// Demo mode runs its own `ChatsService`, kept apart from the user's: its
/// defaults are a throwaway suite and it never loads a page.
@MainActor
enum DemoChats {
    private static let suite = "com.dk2la.pocket.demo-chats"

    /// The account the sample message pill names. No such account exists,
    /// so the pill only shows; clicking it opens nothing.
    static let sampleAccountID = "demo-telegram"

    /// A service for demo mode, or nil when its throwaway defaults cannot
    /// be made.
    static func makeService() -> ChatsService? {
        guard let defaults = UserDefaults(suiteName: suite) else { return nil }
        // A demo that crashed leaves its suite behind: start clean.
        defaults.removePersistentDomain(forName: suite)
        return ChatsService(defaults: defaults) { account in
            DemoChatConnection(account: account)
        }
    }

    /// Forgets the demo's throwaway defaults.
    static func discardDefaults() {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }
}

/// A demo account's page: never loads anything, so an account added during
/// a demo cannot reach a real messenger.
@MainActor
final class DemoChatConnection: ChatConnection {
    let account: ChatAccount
    var onEvent: ((ChatEvent) -> Void)?

    init(account: ChatAccount) { self.account = account }

    func connect() async { onEvent?(.stateChanged(.online)) }
    func disconnect() {}
    func signOut() async {}
}
