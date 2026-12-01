import Foundation

/// The mail account's secrets: the password and the sign-in (refresh) key,
/// each in a Keychain entry of its own, both named by the email address.
/// Separate services rather than one service with two account names: an
/// address may hold almost any character, so no naming scheme inside one
/// service is safe from a collision. Removing the account clears both.
@MainActor
final class MailKeychain {
    private let passwords: SecretVault
    private let signInKeys: SecretVault

    init(
        passwords: SecretVault = SecretVault(service: EmailAccountConfig.keychainService),
        signInKeys: SecretVault = SecretVault(service: EmailAccountConfig.signInKeychainService)
    ) {
        self.passwords = passwords
        self.signInKeys = signInKeys
    }

    /// The sign-in keys' vault, for `SignInAccessKeys` to keep them in.
    var signInKeyVault: SecretVault { signInKeys }

    func password(for email: String) -> String? {
        passwords.secret(account: email)
    }

    func setPassword(_ password: String, for email: String) throws {
        try passwords.set(password, account: email)
    }

    func signInKey(for email: String) -> String? {
        signInKeys.secret(account: email)
    }

    func setSignInKey(_ key: String, for email: String) throws {
        try signInKeys.set(key, account: email)
    }

    func removeAll(for email: String) {
        passwords.delete(account: email)
        signInKeys.delete(account: email)
    }
}
