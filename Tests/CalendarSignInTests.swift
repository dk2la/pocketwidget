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
}
