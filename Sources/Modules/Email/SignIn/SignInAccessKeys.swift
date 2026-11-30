import Foundation

/// The access keys of signed-in accounts, for any purpose. Every request
/// asks here and gets a key that is good for a while yet; one close to its
/// expiry is renewed first, quietly. Callers that ask while a renewal is
/// under way share it: one request to the provider, whatever the number of
/// connections opening at once.
///
/// Accounts are named by the caller: Mail by the address, Calendar by the
/// account's stable id. Access keys live in memory only. The refresh key
/// lives in `refreshKeys` (a Keychain service of the caller's purpose, so a
/// mail key and a calendar key for one address never share an entry) and
/// is replaced when the provider hands out a new one on renewal.
///
/// `MailSignInError.accessRevoked` means the provider will not renew any
/// more (or there is no refresh key at all): only signing in again helps.
/// Anything else, `.unreachable` above all, leaves the account as it is and
/// the next request tries again.
@MainActor
final class SignInAccessKeys {
    /// Trades a refresh key for a new access key: `MailSignIn.refresh`.
    typealias Renew = @Sendable (MailSignInProvider, String) async throws -> MailTokenRenewal

    private let refreshKeys: SecretVault
    private let now: () -> Date
    private let renewAtProvider: Renew
    private var tokens: [String: MailAccessToken] = [:]
    /// The renewal under way per account, and the tag it was started
    /// under; `forget` drops the tag so a late answer is not stored.
    private var renewals: [String: (tag: UUID, task: Task<MailAccessToken, Error>)] = [:]

    init(refreshKeys: SecretVault, now: @escaping () -> Date = { Date() }, renew: @escaping Renew) {
        self.refreshKeys = refreshKeys
        self.now = now
        self.renewAtProvider = renew
    }

    /// Keeps what a finished sign-in for `account` gave: the refresh key in
    /// the Keychain, the first access key in memory.
    func store(_ result: MailSignInResult, for account: String) throws {
        try refreshKeys.set(result.refreshToken, account: account)
        tokens[account] = result.accessToken
    }

    /// A key that is valid for a request to finish, renewed first if needed.
    func accessToken(for account: String, provider: MailSignInProvider) async throws -> MailAccessToken {
        if let token = tokens[account], token.isValid(at: now()) {
            return token
        }
        return try await renew(account, provider: provider)
    }

    /// The server refused `rejected` although it looked valid (revoked and
    /// granted again, a clock off): a new key, unless another request has
    /// already replaced that one.
    func renewedAccessToken(
        for account: String, provider: MailSignInProvider, rejected: String
    ) async throws -> MailAccessToken {
        if let token = tokens[account], token.value != rejected, token.isValid(at: now()) {
            return token
        }
        tokens[account] = nil
        return try await renew(account, provider: provider)
    }

    /// A refresh key is saved for `account`: it was signed in and not
    /// forgotten since.
    func hasRefreshKey(for account: String) -> Bool {
        refreshKeys.secret(account: account) != nil
    }

    /// Removes the account's keys, its Keychain entry included.
    func forget(_ account: String) {
        tokens[account] = nil
        renewals[account]?.task.cancel()
        renewals[account] = nil
        refreshKeys.delete(account: account)
    }

    private func renew(_ account: String, provider: MailSignInProvider) async throws -> MailAccessToken {
        if let running = renewals[account] {
            return try await running.task.value
        }
        guard let refreshToken = refreshKeys.secret(account: account) else {
            throw MailSignInError.accessRevoked
        }
        let tag = UUID()
        let renewAtProvider = renewAtProvider
        let task = Task<MailAccessToken, Error> {
            defer {
                if renewals[account]?.tag == tag { renewals[account] = nil }
            }
            let renewal = try await renewAtProvider(provider, refreshToken)
            // Forgotten meanwhile: nothing of it is kept.
            guard renewals[account]?.tag == tag else { throw MailSignInError.cancelled }
            if let rotated = renewal.refreshToken {
                try? refreshKeys.set(rotated, account: account)
            }
            tokens[account] = renewal.accessToken
            return renewal.accessToken
        }
        renewals[account] = (tag, task)
        return try await task.value
    }
}
