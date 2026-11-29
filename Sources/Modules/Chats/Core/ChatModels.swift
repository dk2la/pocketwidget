import Foundation

/// A messenger the Chats module can show. Each one is its own web client,
/// embedded: the module is quick access to the messenger as it is, not a
/// chat client of Pocket's own.
enum Messenger: String, Codable, CaseIterable, Identifiable, Sendable {
    case telegram
    case slack
    case mattermost
    case whatsapp

    var id: String { rawValue }

    /// Brand names are not translated.
    var title: String {
        switch self {
        case .telegram: "Telegram"
        case .slack: "Slack"
        case .mattermost: "Mattermost"
        case .whatsapp: "WhatsApp"
        }
    }

    /// SF Symbol used where no brand artwork is bundled.
    var icon: String {
        switch self {
        case .telegram: "paperplane.fill"
        case .slack: "number"
        case .mattermost: "bubble.left.and.bubble.right.fill"
        case .whatsapp: "phone.bubble.fill"
        }
    }

    /// Mattermost needs its server's address before there is a page to
    /// show; every other messenger signs in inside its own page.
    var needsServerAddress: Bool { self == .mattermost }

    /// The panel width a messenger needs at least. Web clients lay
    /// themselves out for a desktop window and break below ~700pt.
    var minimumPanelWidth: Double { 700 }
}

/// One added account: a browser session of one messenger. Only non-secret
/// data lives here — it is persisted as JSON in UserDefaults; the session
/// itself is in the account's own WebKit data store.
struct ChatAccount: Codable, Identifiable, Hashable, Sendable {
    /// Stable local id (a UUID string). Also names the account's data store.
    var id: String
    var messenger: Messenger
    /// What the account dropdown shows: "Telegram", "Slack 2",
    /// "chat.example.com".
    var title: String
    /// Optional second line in Settings.
    var subtitle: String?
    /// Non-secret settings: the data store id, Mattermost's server address.
    /// Keys are owned by `WebClientAccounts`.
    var config: [String: String] = [:]
    /// Keep the page loaded in the background so its notifications arrive.
    /// Off by default (a signed-in page costs hundreds of MB).
    var backgroundNotifications = false
    var addedAt: Date = Date()

    init(
        id: String = UUID().uuidString,
        messenger: Messenger,
        title: String,
        subtitle: String? = nil,
        config: [String: String] = [:],
        backgroundNotifications: Bool = false,
        addedAt: Date = Date()
    ) {
        self.id = id
        self.messenger = messenger
        self.title = title
        self.subtitle = subtitle
        self.config = config
        self.backgroundNotifications = backgroundNotifications
        self.addedAt = addedAt
    }
}

/// Where a notification leads: one account's page. The page does not say
/// which chat a notification is about, so there is nothing finer.
struct ChatTarget: Hashable, Sendable {
    var accountID: String
}

/// One new message on the live event pill.
struct ChatNotification: Hashable, Sendable {
    var target: ChatTarget
    var messenger: Messenger
    var senderName: String
    var preview: String
}
