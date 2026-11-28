import Foundation
import OSLog
import Security

/// Where `SecretVault` keeps secrets for one service: the Keychain in the
/// app, a dictionary in tests.
protocol SecretStore {
    func setPassword(_ value: String, account: String) throws
    func password(account: String) throws -> String?
    func deletePassword(account: String) throws
}

/// Minimal generic-password Keychain wrapper. Uses the legacy file keychain
/// deliberately: without an application-identifier entitlement (which needs
/// a provisioning profile) the data-protection keychain would fail with
/// errSecMissingEntitlement.
///
/// Access-prompt model of the legacy keychain: the app that CREATES an item
/// reads it silently forever; any app with a different code signature hits
/// the password dialog. Hence two rules embodied here:
/// - Builds must be signed with a stable identity (Support/Signing.xcconfig),
///   or every rebuild is "a different app".
/// - Saving replaces the item (delete + add) rather than updating it, so the
///   item is always owned by the signature of the running build.
struct KeychainStore: SecretStore {
    let service: String

    enum KeychainError: Error {
        case status(OSStatus)
    }

    private static let log = Logger(subsystem: "com.dk2la.pocket", category: "keychain")

    /// Stores or replaces the secret for `account`. The value itself is
    /// never logged. Replacement is delete + add, NOT SecItemUpdate: update
    /// keeps the existing item's ACL, which may still point at a build with
    /// a different signature — the source of endless access prompts. A fresh
    /// add makes the running build the item's owner, which reads silently.
    func setPassword(_ value: String, account: String) throws {
        try check(SecItemDelete(query(account) as CFDictionary), "replace-delete", allowingNotFound: true)
        var add = query(account)
        add[kSecValueData as String] = Data(value.utf8)
        try check(SecItemAdd(add as CFDictionary, nil), "set")
    }

    func password(account: String) throws -> String? {
        var query = query(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else {
            Self.log.error("get failed status=\(status, privacy: .public) service=\(self.service, privacy: .public)")
            throw KeychainError.status(status)
        }
        return String(data: data, encoding: .utf8)
    }

    func deletePassword(account: String) throws {
        try check(SecItemDelete(query(account) as CFDictionary), "delete", allowingNotFound: true)
    }

    private func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    private func check(_ status: OSStatus, _ operation: String, allowingNotFound: Bool = false) throws {
        guard status == errSecSuccess || (allowingNotFound && status == errSecItemNotFound) else {
            Self.log.error("\(operation, privacy: .public) failed status=\(status, privacy: .public) service=\(self.service, privacy: .public)")
            throw KeychainError.status(status)
        }
    }
}

/// KeychainStore plus a per-launch in-memory cache. Every Keychain read is a
/// potential access prompt, so a secret is read from the store at most once
/// per launch; writes and deletes keep the cache honest. This is the one
/// place that policy lives — services should not talk to KeychainStore
/// directly for secrets they read repeatedly.
@MainActor
final class SecretVault {
    private let store: any SecretStore
    private var cache: [String: String] = [:]

    init(service: String) {
        store = KeychainStore(service: service)
    }

    /// Any backing store — tests pass an in-memory one.
    init(store: any SecretStore) {
        self.store = store
    }

    /// The secret for `account`, or nil when absent or empty.
    func secret(account: String) -> String? {
        if let cached = cache[account] {
            return cached.isEmpty ? nil : cached
        }
        let stored = (try? store.password(account: account)) ?? ""
        cache[account] = stored
        return stored.isEmpty ? nil : stored
    }

    func set(_ value: String, account: String) throws {
        try store.setPassword(value, account: account)
        cache[account] = value
    }

    func delete(account: String) {
        try? store.deletePassword(account: account)
        cache[account] = nil
    }
}
