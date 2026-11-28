import XCTest

/// How a mail account is saved: the account shape in UserDefaults and its
/// secrets in the Keychain (here an in-memory store).
@MainActor
final class MailAccountTests: XCTestCase {
    /// Exactly what the 0.3.x release writes: no authentication field.
    func testAccountSavedBeforeSignInDecodesAsPassword() throws {
        let json = """
        {"email":"d@example.com","imapHost":"imap.gmail.com","imapPort":993,
         "smtpHost":"smtp.gmail.com","smtpPort":465,"smtpUsesSTARTTLS":false,"presetID":"gmail"}
        """
        let config = try JSONDecoder().decode(EmailAccountConfig.self, from: Data(json.utf8))

        XCTAssertEqual(config.auth, .password)
        XCTAssertEqual(config.email, "d@example.com")
        XCTAssertEqual(config.smtpPort, 465)
    }

    func testAccountRoundTripsWithItsAuthenticationKind() throws {
        for auth in [EmailAuthKind.password, .signIn] {
            let config = EmailAccountConfig(
                email: "d@example.com",
                imapHost: "imap.example.com",
                imapPort: 993,
                smtpHost: "smtp.example.com",
                smtpPort: 587,
                smtpUsesSTARTTLS: true,
                presetID: "custom",
                auth: auth
            )
            let data = try JSONEncoder().encode(config)
            XCTAssertEqual(try JSONDecoder().decode(EmailAccountConfig.self, from: data), config)
        }
    }

    // MARK: - Saving over the account

    private static func account(_ email: String, _ auth: EmailAuthKind, host: String = "imap.gmail.com") -> EmailAccountConfig {
        EmailAccountConfig(
            email: email, imapHost: host, imapPort: 993, smtpHost: "smtp.gmail.com", smtpPort: 465,
            smtpUsesSTARTTLS: false, presetID: "gmail", auth: auth
        )
    }

    /// Signing in again to the same mailbox keeps the letters on screen.
    func testSigningInAgainToTheSameMailboxKeepsTheLetters() {
        let saved = Self.account("d@example.com", .signIn)
        XCTAssertTrue(Self.account("d@example.com", .signIn).keepsLetters(replacing: saved))
    }

    /// A password save starts the lists over, as it always did, even for
    /// the same address.
    func testSavingAPasswordStartsTheListsOver() {
        let saved = Self.account("d@example.com", .password)
        XCTAssertFalse(Self.account("d@example.com", .password).keepsLetters(replacing: saved))
        XCTAssertFalse(Self.account("d@example.com", .password).keepsLetters(replacing: Self.account("d@example.com", .signIn)))
    }

    func testAnotherMailboxStartsTheListsOver() {
        let saved = Self.account("d@example.com", .signIn)
        XCTAssertFalse(Self.account("e@example.com", .signIn).keepsLetters(replacing: saved))
        XCTAssertFalse(Self.account("d@example.com", .signIn, host: "imap.other.com").keepsLetters(replacing: saved))
        XCTAssertFalse(Self.account("d@example.com", .signIn).keepsLetters(replacing: nil))
    }

    // MARK: - Keychain

    private final class InMemorySecretStore: SecretStore {
        var items: [String: String] = [:]
        func setPassword(_ value: String, account: String) throws { items[account] = value }
        func password(account: String) throws -> String? { items[account] }
        func deletePassword(account: String) throws { items[account] = nil }
    }

    func testPasswordAndSignInKeyLiveInSeparateEntries() {
        let passwords = InMemorySecretStore()
        let signInKeys = InMemorySecretStore()
        let keychain = MailKeychain(passwords: SecretVault(store: passwords), signInKeys: SecretVault(store: signInKeys))

        try? keychain.setPassword("app-password", for: "d@example.com")
        try? keychain.setSignInKey("refresh-key", for: "d@example.com")

        XCTAssertEqual(keychain.password(for: "d@example.com"), "app-password")
        XCTAssertEqual(keychain.signInKey(for: "d@example.com"), "refresh-key")
        XCTAssertEqual(passwords.items, ["d@example.com": "app-password"])
        XCTAssertEqual(signInKeys.items, ["d@example.com": "refresh-key"])
    }

    func testRemovingTheAccountClearsBothEntries() {
        let passwords = InMemorySecretStore()
        let signInKeys = InMemorySecretStore()
        let keychain = MailKeychain(passwords: SecretVault(store: passwords), signInKeys: SecretVault(store: signInKeys))
        try? keychain.setPassword("app-password", for: "d@example.com")
        try? keychain.setSignInKey("refresh-key", for: "d@example.com")

        keychain.removeAll(for: "d@example.com")

        XCTAssertNil(keychain.password(for: "d@example.com"))
        XCTAssertNil(keychain.signInKey(for: "d@example.com"))
        XCTAssertTrue(passwords.items.isEmpty)
        XCTAssertTrue(signInKeys.items.isEmpty)
    }

    /// A credential ends up in log lines and error text by accident far
    /// more easily than on purpose; its description never carries the secret.
    func testCredentialDescriptionHidesTheSecret() {
        XCTAssertFalse(String(describing: MailCredential.password("hunter2")).contains("hunter2"))
        XCTAssertFalse(String(describing: MailCredential.accessToken("fake-token.token")).contains("ya29"))
        XCTAssertFalse(String(reflecting: MailCredential.accessToken("fake-token.token")).contains("ya29"))
    }
}
