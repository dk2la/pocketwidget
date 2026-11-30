import Foundation

/// One connected online calendar account. Only who it is: no event data and
/// no keys — the refresh key lives in the Keychain under `id`
/// (`CalendarSignInKeychain`).
struct CalendarAccount: Codable, Equatable, Identifiable, Sendable {
    /// Stable for the account's life (a UUID string); also its calendar
    /// source id, the prefix of its calendar and event identifiers, and
    /// the name of its Keychain entry. Never the address, so signing in
    /// again or two accounts at one address never collide.
    let id: String
    let provider: SignInProviderKind
    /// The address the provider reported at sign-in; the group title in
    /// the picker.
    let address: String

    /// The same person at the same provider, whatever the address's case.
    func isSame(provider: SignInProviderKind, address: String) -> Bool {
        self.provider == provider && self.address.caseInsensitiveCompare(address) == .orderedSame
    }
}

/// Where the connected accounts are remembered: app defaults, next to the
/// other `calendar.*` settings.
@MainActor
struct CalendarAccountStore {
    static let defaultsKey = "calendar.accounts"

    let defaults: UserDefaults

    func load() -> [CalendarAccount] {
        guard let data = defaults.data(forKey: Self.defaultsKey) else { return [] }
        return (try? JSONDecoder().decode([CalendarAccount].self, from: data)) ?? []
    }

    func save(_ accounts: [CalendarAccount]) {
        guard let data = try? JSONEncoder().encode(accounts) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }
}
