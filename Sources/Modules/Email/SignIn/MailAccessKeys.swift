import Foundation

/// The access keys of signed-in mailboxes, by address: `SignInAccessKeys`
/// over the mail sign-in Keychain entries. Every fresh IMAP or SMTP
/// connection asks here; see `SignInAccessKeys` for renewal and errors.
/// Forgetting a mailbox clears its password entry too.
@MainActor
final class MailAccessKeys {
    /// Trades a refresh key for a new access key: `MailSignIn.refresh`.
    typealias Renew = SignInAccessKeys.Renew

    private let keychain: MailKeychain
    private let keys: SignInAccessKeys

    init(keychain: MailKeychain, now: @escaping () -> Date = { Date() }, renew: @escaping Renew) {
        self.keychain = keychain
        keys = SignInAccessKeys(refreshKeys: keychain.signInKeyVault, now: now, renew: renew)
    }

    /// Keeps what a finished sign-in for `email` gave: the refresh key in
    /// the Keychain, the first access key in memory.
    func store(_ result: MailSignInResult, for email: String) throws {
        try keys.store(result, for: email)
    }

    /// A key that is valid for a login to finish, renewed first if needed.
    func accessToken(for email: String, provider: MailSignInProvider) async throws -> MailAccessToken {
        try await keys.accessToken(for: email, provider: provider)
    }

    /// The server refused `rejected` although it looked valid: a new key,
    /// unless another connection has already replaced that one.
    func renewedAccessToken(
        for email: String, provider: MailSignInProvider, rejected: String
    ) async throws -> MailAccessToken {
        try await keys.renewedAccessToken(for: email, provider: provider, rejected: rejected)
    }

    /// Removes the account's keys, the Keychain entries included.
    func forget(_ email: String) {
        keys.forget(email)
        keychain.removeAll(for: email)
    }
}
