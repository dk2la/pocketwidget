import XCTest

/// Sign-in for a calendar account: the same registrations as Mail, its own
/// permissions, and keys kept apart from the mail ones.
final class CalendarSignInTests: XCTestCase {
    /// The scopes the authorization address asks for.
    private func scopes(_ provider: MailSignInProvider) -> [String] {
        let url = MailSignIn.authorizationURL(
            provider: provider.withClientID("test-client"),
            redirectURI: URL(string: "http://127.0.0.1:5000/")!,
            state: "state", challenge: "challenge", loginHint: ""
        )
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let scope = items.first { $0.name == "scope" }?.value ?? ""
        return scope.split(separator: " ").map(String.init)
    }

    func testGoogleCalendarSignInAsksForEventsAndCalendarListButNotMail() {
        XCTAssertEqual(
            scopes(SignInProviderKind.google.provider(for: .calendar)),
            [
                "https://www.googleapis.com/auth/calendar.events",
                "https://www.googleapis.com/auth/calendar.calendarlist.readonly",
                "openid",
                "email",
            ]
        )
    }

    func testMicrosoftCalendarSignInAsksForGraphCalendarsButNotOutlookMail() {
        XCTAssertEqual(
            scopes(SignInProviderKind.microsoft.provider(for: .calendar)),
            ["https://graph.microsoft.com/Calendars.ReadWrite", "offline_access", "openid", "email", "profile"]
        )
    }

    func testYandexCalendarSignInAsksForTheCalendarButNotMail() {
        XCTAssertEqual(scopes(SignInProviderKind.yandex.provider(for: .calendar)), ["calendar:all", "login:email"])
    }

    func testNoSignInMixesMailAndCalendarPermissions() {
        let calendarWords = ["calendar", "Calendars"]
        let mailWords = ["mail.google.com", "IMAP", "SMTP", "mail:"]
        for kind in SignInProviderKind.allCases {
            let mail = scopes(kind.provider(for: .mail))
            let calendar = scopes(kind.provider(for: .calendar))
            XCTAssertFalse(mail.contains { scope in calendarWords.contains { scope.contains($0) } }, "\(kind) mail: \(mail)")
            XCTAssertFalse(calendar.contains { scope in mailWords.contains { scope.contains($0) } }, "\(kind) calendar: \(calendar)")
        }
    }

    func testMailSignInIsTheSameAsBefore() {
        XCTAssertEqual(SignInProviderKind.google.provider(for: .mail), .google)
        XCTAssertEqual(SignInProviderKind.microsoft.provider(for: .mail), .microsoft)
        XCTAssertEqual(SignInProviderKind.yandex.provider(for: .mail), .yandex)
        XCTAssertEqual(MailSignInProvider.yandex.purpose, .mail)
        XCTAssertEqual(MailSignInProvider.yandex.kind, .yandex)
    }

    /// One registration per provider: everything but the permissions is
    /// shared by both purposes.
    func testBothPurposesShareTheRegistration() {
        for kind in SignInProviderKind.allCases {
            let mail = kind.provider(for: .mail)
            let calendar = kind.provider(for: .calendar)
            XCTAssertEqual(calendar.purpose, .calendar)
            XCTAssertEqual(calendar.kind, kind)
            XCTAssertEqual(calendar.name, mail.name)
            XCTAssertEqual(calendar.clientID, mail.clientID)
            XCTAssertEqual(calendar.tokenURL, mail.tokenURL)
            XCTAssertEqual(calendar.authorizationURL, mail.authorizationURL)
            XCTAssertEqual(calendar.redirect, mail.redirect)
            XCTAssertEqual(calendar.addressSource, mail.addressSource)
        }
    }

    func testProviderWithoutIdentifierCannotSignInForEitherPurpose() {
        for kind in SignInProviderKind.allCases {
            XCTAssertFalse(kind.provider(for: .calendar).withClientID("").isSignInCapable)
            XCTAssertFalse(kind.provider(for: .mail).withClientID("").isSignInCapable)
            XCTAssertTrue(kind.provider(for: .calendar).withClientID("id").isSignInCapable)
        }
        // This build has no identifiers: no button for anyone.
        XCTAssertEqual(SignInProviderKind.available(for: .calendar), [])
        XCTAssertEqual(SignInProviderKind.available(for: .mail), [])
    }

    // MARK: - Keys

    /// One in-memory Keychain: generic passwords by service and account.
    private final class Keychain: @unchecked Sendable {
        var items: [String: String] = [:]

        func store(service: String) -> some SecretStore { ServiceStore(keychain: self, service: service) }
    }

    /// One service of the in-memory Keychain.
    private struct ServiceStore: SecretStore {
        let keychain: Keychain
        let service: String
        func setPassword(_ value: String, account: String) throws { keychain.items["\(service)|\(account)"] = value }
        func password(account: String) throws -> String? { keychain.items["\(service)|\(account)"] }
        func deletePassword(account: String) throws { keychain.items["\(service)|\(account)"] = nil }
    }

    private func result(_ refreshKey: String) -> MailSignInResult {
        MailSignInResult(
            email: "ann@gmail.com", refreshToken: refreshKey,
            accessToken: MailAccessToken(value: "fake-token", expiresAt: .distantFuture)
        )
    }

    @MainActor
    func testCalendarAndMailKeysForTheSameAddressNeverShareAnEntry() throws {
        let keychain = Keychain()
        let mail = MailAccessKeys(
            keychain: MailKeychain(
                passwords: SecretVault(store: keychain.store(service: EmailAccountConfig.keychainService)),
                signInKeys: SecretVault(store: keychain.store(service: EmailAccountConfig.signInKeychainService))
            ),
            renew: { _, _ in throw MailSignInError.unreachable }
        )
        let calendar = CalendarSignInKeychain.accessKeys(
            refreshKeys: SecretVault(store: keychain.store(service: CalendarSignInKeychain.service)),
            renew: { _, _ in throw MailSignInError.unreachable }
        )
        // Even were a calendar account named by its address, the entries differ.
        try mail.store(result("mail-key"), for: "ann@gmail.com")
        try calendar.store(result("calendar-key"), for: "ann@gmail.com")
        XCTAssertEqual(keychain.items, [
            "com.dk2la.pocket.email.signin|ann@gmail.com": "mail-key",
            "com.dk2la.pocket.calendar.signin|ann@gmail.com": "calendar-key",
        ])

        calendar.forget("ann@gmail.com")
        XCTAssertEqual(keychain.items, ["com.dk2la.pocket.email.signin|ann@gmail.com": "mail-key"])
        try calendar.store(result("calendar-key"), for: "ann@gmail.com")
        mail.forget("ann@gmail.com")
        XCTAssertEqual(keychain.items, ["com.dk2la.pocket.calendar.signin|ann@gmail.com": "calendar-key"])
    }
}
