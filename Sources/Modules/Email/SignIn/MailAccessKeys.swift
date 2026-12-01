import Foundation

/// The access keys of signed-in accounts. Every fresh IMAP or SMTP
/// connection asks here and gets a key that is good for a while yet; one
/// close to its expiry is renewed first, quietly. Callers that ask while a
/// renewal is under way share it: one request to the provider, whatever
/// the number of connections opening at once.
///
/// Access keys live in memory only. The refresh key lives in the Keychain
/// and is replaced when the provider hands out a new one on renewal.
///
/// `MailSignInError.accessRevoked` means the provider will not renew any
/// more (or there is no refresh key at all): only signing in again helps.
/// Anything else, `.unreachable` above all, leaves the account as it is and
/// the next connection tries again.
@MainActor
final class MailAccessKeys {
    /// Trades a refresh key for a new access key: `MailSignIn.refresh`.
    typealias Renew = @Sendable (MailSignInProvider, String) async throws -> MailTokenRenewal

    private let keychain: MailKeychain
    private let now: () -> Date
    private let renewAtProvider: Renew
    private var tokens: [String: MailAccessToken] = [:]
    /// The renewal under way per address, and the tag it was started
    /// under; `forget` drops the tag so a late answer is not stored.
    private var renewals: [String: (tag: UUID, task: Task<MailAccessToken, Error>)] = [:]

    init(keychain: MailKeychain, now: @escaping () -> Date = { Date() }, renew: @escaping Renew) {
        self.keychain = keychain
        self.now = now
        self.renewAtProvider = renew
    }

    /// Keeps what a finished sign-in for `email` gave: the refresh key in
    /// the Keychain, the first access key in memory.
    func store(_ result: MailSignInResult, for email: String) throws {
        try keychain.setSignInKey(result.refreshToken, for: email)
        tokens[email] = result.accessToken
    }

    /// A key that is valid for a login to finish, renewed first if needed.
    func accessToken(for email: String, provider: MailSignInProvider) async throws -> MailAccessToken {
        if let token = tokens[email], token.isValid(at: now()) {
            return token
        }
        return try await renew(email, provider: provider)
    }

    /// The server refused `rejected` although it looked valid (revoked and
    /// granted again, a clock off): a new key, unless another connection
    /// has already replaced that one.
    func renewedAccessToken(
        for email: String, provider: MailSignInProvider, rejected: String
    ) async throws -> MailAccessToken {
        if let token = tokens[email], token.value != rejected, token.isValid(at: now()) {
            return token
        }
        tokens[email] = nil
        return try await renew(email, provider: provider)
    }

    /// Removes the account's keys, the Keychain entries included.
    func forget(_ email: String) {
        tokens[email] = nil
        renewals[email]?.task.cancel()
        renewals[email] = nil
        keychain.removeAll(for: email)
    }

    private func renew(_ email: String, provider: MailSignInProvider) async throws -> MailAccessToken {
        if let running = renewals[email] {
            return try await running.task.value
        }
        guard let refreshToken = keychain.signInKey(for: email) else {
            throw MailSignInError.accessRevoked
        }
        let tag = UUID()
        let renewAtProvider = renewAtProvider
        let task = Task<MailAccessToken, Error> {
            defer {
                if renewals[email]?.tag == tag { renewals[email] = nil }
            }
            let renewal = try await renewAtProvider(provider, refreshToken)
            // Forgotten meanwhile: nothing of it is kept.
            guard renewals[email]?.tag == tag else { throw MailSignInError.cancelled }
            if let rotated = renewal.refreshToken {
                try? keychain.setSignInKey(rotated, for: email)
            }
            tokens[email] = renewal.accessToken
            return renewal.accessToken
        }
        renewals[email] = (tag, task)
        return try await task.value
    }
}
