import Foundation

// Calendar sign-in: the registrations Mail uses (`MailSignInProvider`),
// with calendar permissions instead of mail ones, and keys of its own.
// Checked against each provider's documentation on 2026-11-30.

/// Where calendar accounts' refresh keys live: a Keychain service of their
/// own, one entry per account, named by the account's stable id (never by
/// its address). A mail sign-in for the same address keeps its key under
/// Mail's service, so removing one never touches the other.
enum CalendarSignInKeychain {
    static let service = "com.dk2la.pocket.calendar.signin"

    /// Access keys for calendar accounts, by account id.
    @MainActor
    static func accessKeys(
        refreshKeys: SecretVault = SecretVault(service: service),
        now: @escaping () -> Date = { Date() },
        renew: @escaping SignInAccessKeys.Renew
    ) -> SignInAccessKeys {
        SignInAccessKeys(refreshKeys: refreshKeys, now: now, renew: renew)
    }
}

extension SignInProviderKind {
    /// What Calendar asks for: reading and writing events, listing the
    /// calendars, and the address. Nothing of the mailbox.
    ///
    /// - Google, "Choose Google Calendar API scopes"
    ///   (developers.google.com/workspace/calendar/api/auth):
    ///   `calendar.events` views and edits events on all calendars;
    ///   `calendar.calendarlist.readonly` lists the subscribed calendars,
    ///   which `calendarList.list` accepts (its reference page). Both are
    ///   "sensitive", not "restricted" like `https://mail.google.com/`.
    ///   `openid email` put the address into the id_token
    ///   (developers.google.com/identity/openid-connect/openid-connect).
    /// - Microsoft, "Microsoft Graph permissions reference"
    ///   (learn.microsoft.com/graph/permissions-reference):
    ///   `Calendars.ReadWrite`, delegated, no admin consent; it covers
    ///   `GET /me/calendars`, listing and creating events, for personal and
    ///   work accounts ("List calendars", "List events", "Create event").
    ///   An access token is for one resource only ("Scopes and permissions
    ///   in the Microsoft identity platform", "Resources and scopes" in the
    ///   MSAL docs), so Graph and Outlook's IMAP cannot share a sign-in.
    ///   `offline_access openid email profile` as for Mail.
    /// - Yandex ID: `calendar:all` is the "Calendar" right picked when the
    ///   app is registered; Yandex documents the right but not its
    ///   identifier, so it is to be confirmed on the app's page
    ///   (oauth.yandex.com/client/<id>/info). `login:email` as for Mail
    ///   (yandex.ru/dev/id/doc/en/user-information). Yandex 360
    ///   "Service applications" (yandex.ru/support/yandex-360/business/
    ///   admin/en/security-service-applications) says an OAuth key opens
    ///   CalDAV at `caldav.yandex.ru` with `Authorization: OAuth <key>`.
    var calendarScopes: [String] {
        switch self {
        case .google:
            [
                "https://www.googleapis.com/auth/calendar.events",
                "https://www.googleapis.com/auth/calendar.calendarlist.readonly",
                "openid",
                "email",
            ]
        case .microsoft:
            [
                "https://graph.microsoft.com/Calendars.ReadWrite",
                "offline_access",
                "openid",
                "email",
                "profile",
            ]
        case .yandex:
            ["calendar:all", "login:email"]
        }
    }
}
