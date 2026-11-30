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
}
