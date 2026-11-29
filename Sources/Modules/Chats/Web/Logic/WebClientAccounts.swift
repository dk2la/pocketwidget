import Foundation

/// An account is a browser session: the identifier of the persistent data
/// store that holds the page's cookies and IndexedDB, plus Mattermost's
/// server. Each account has its own store, so several accounts of one
/// messenger stay signed in side by side.
enum WebClientAccounts {
    /// `ChatAccount.config` key holding the data store's UUID.
    static let dataStoreKey = "dataStoreID"
    /// `ChatAccount.config` key holding Mattermost's server address.
    static let serverKey = "serverURL"

    /// The data store of an account: the one saved in its config, else the
    /// account id itself when that is a UUID (it is, for every account
    /// Pocket creates), else a UUID derived from the id so the same account
    /// always finds the same session.
    static func dataStoreID(for account: ChatAccount) -> UUID {
        if let stored = account.config[dataStoreKey].flatMap(UUID.init(uuidString:)) { return stored }
        if let own = UUID(uuidString: account.id) { return own }
        return derivedID(from: account.id, messenger: account.messenger)
    }

    /// "Slack", then "Slack 2", "Slack 3"… — the first free one.
    static func title(_ base: String, existing: [ChatAccount]) -> String {
        let taken = Set(existing.map(\.title))
        if !taken.contains(base) { return base }
        var number = 2
        while taken.contains("\(base) \(number)") { number += 1 }
        return "\(base) \(number)"
    }

    /// The account "Add" creates for a messenger that signs in inside its
    /// page (QR code, email code): there is no step in Pocket.
    static func newAccount(_ messenger: Messenger, existing: [ChatAccount]) -> ChatAccount {
        let id = UUID().uuidString
        return ChatAccount(
            id: id,
            messenger: messenger,
            title: title(messenger.title, existing: existing),
            config: [dataStoreKey: id]
        )
    }

    /// A Mattermost account on `server`, titled after its host.
    static func newMattermostAccount(server: MattermostServer, existing: [ChatAccount]) -> ChatAccount {
        let id = UUID().uuidString
        return ChatAccount(
            id: id,
            messenger: .mattermost,
            title: title(server.host, existing: existing),
            config: [dataStoreKey: id, serverKey: server.baseURL.absoluteString]
        )
    }

    /// The Mattermost server an account was added for.
    static func server(of account: ChatAccount) -> MattermostServer? {
        account.config[serverKey].flatMap(MattermostServer.init(input:))
    }

    /// A stable UUID (version 5 layout) from any text: two FNV-1a passes
    /// fill its 16 bytes. Not a security feature — it only has to be the
    /// same every launch and differ between accounts.
    private static func derivedID(from text: String, messenger: Messenger) -> UUID {
        let bytes = Array(("pocket.\(messenger.rawValue)." + text).utf8)
        let high = fnv1a(bytes)
        let low = fnv1a(bytes + [0xFF])
        var raw: [UInt8] = []
        for word in [high, low] {
            for shift in stride(from: 56, through: 0, by: -8) {
                raw.append(UInt8(truncatingIfNeeded: word >> UInt64(shift)))
            }
        }
        raw[6] = (raw[6] & 0x0F) | 0x50
        raw[8] = (raw[8] & 0x3F) | 0x80
        return UUID(uuid: (
            raw[0], raw[1], raw[2], raw[3], raw[4], raw[5], raw[6], raw[7],
            raw[8], raw[9], raw[10], raw[11], raw[12], raw[13], raw[14], raw[15]
        ))
    }

    private static func fnv1a(_ bytes: [UInt8]) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in bytes {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash
    }
}
