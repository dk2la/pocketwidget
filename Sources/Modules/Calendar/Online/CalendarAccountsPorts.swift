import Foundation

/// The provider's sign-in as calendar accounts see it: `MailSignIn` in the
/// app, a scripted browser in tests.
@MainActor
protocol CalendarAccountSignIn: AnyObject {
    /// Opens the provider's page and waits for the person to finish there.
    /// Throws `MailSignInError` (`.cancelled` after `cancel()`).
    func signIn(provider: MailSignInProvider, loginHint: String?) async throws -> MailSignInResult
    /// Stops the wait; the pending `signIn` throws `.cancelled`.
    func cancel()
}

/// The browser sign-in Mail uses, with the return page in the app's
/// language. Calendar has its own `MailSignIn`, so a calendar sign-in never
/// cancels one Mail is waiting on.
@MainActor
final class BrowserCalendarSignIn: CalendarAccountSignIn {
    let signIn: MailSignIn

    init(signIn: MailSignIn = MailSignIn()) {
        self.signIn = signIn
    }

    func signIn(provider: MailSignInProvider, loginHint: String?) async throws -> MailSignInResult {
        try await signIn.signIn(provider: provider, loginHint: loginHint, returnMessage: L10n.t(.mailSignInReturnPage))
    }

    func cancel() {
        let signIn = signIn
        Task { await signIn.cancel() }
    }
}

/// Makes the calendar API client of a provider for an account's address
/// and access key; nil
/// when Pocket has no calendar client for that provider yet, which also
/// hides its "Sign in with …" button.
struct OnlineCalendarClients {
    let make: @MainActor (SignInProviderKind, _ address: String, CalendarAccessKey) -> (any OnlineCalendarClient)?

    @MainActor
    func supports(_ kind: SignInProviderKind) -> Bool {
        make(kind, "", .unusable) != nil
    }

    /// The real clients over the shared HTTP port. The one place a provider
    /// gets its calendar client.
    static func live(transport: @escaping MailSignInTransport = MailSignInHTTP.urlSession) -> OnlineCalendarClients {
        OnlineCalendarClients { kind, address, key in
            switch kind {
            case .google: GoogleCalendarClient(transport: transport, key: key)
            case .microsoft: MicrosoftCalendarClient(transport: transport, key: key)
            // CalDAV needs the address: it decides which events are the
            // account's own. See docs/yandex-caldav-oauth.md.
            case .yandex: YandexCalDAVClient(transport: transport, key: key, accountEmail: address)
            }
        }
    }
}

extension CalendarAccessKey {
    /// For asking a factory whether it has a client; never used to send.
    static let unusable = CalendarAccessKey(
        current: { throw MailSignInError.accessRevoked },
        renewed: { _ in throw MailSignInError.accessRevoked }
    )

    /// The key a sign-in just handed out, for the one calendar-list check
    /// before anything is saved. There is nothing to renew it with yet: a
    /// refusal means the new access does not work.
    static func fresh(_ key: String) -> CalendarAccessKey {
        CalendarAccessKey(current: { key }, renewed: { _ in throw MailSignInError.accessRevoked })
    }

    /// The key of a saved account: kept fresh by the sign-in keys, its
    /// refresh key in the Keychain under the account id.
    @MainActor
    static func saved(accountID: String, provider: MailSignInProvider, keys: SignInAccessKeys) -> CalendarAccessKey {
        CalendarAccessKey(
            current: { try await keys.accessToken(for: accountID, provider: provider).value },
            renewed: { rejected in
                try await keys.renewedAccessToken(for: accountID, provider: provider, rejected: rejected).value
            }
        )
    }
}

extension SignInProviderKind {
    /// The provider's calendar site, for "Open in …" on its events.
    var calendarSiteName: String {
        switch self {
        case .google: "Google Calendar"
        case .microsoft: "Outlook"
        case .yandex: "Yandex Calendar"
        }
    }
}
