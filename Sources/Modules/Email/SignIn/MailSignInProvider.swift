import Foundation

/// What a sign-in is for. Mail and Calendar sign in separately, even for the
/// same address: each grant carries only its own permissions, either can be
/// removed without the other, and Microsoft issues a token for one resource
/// only (Outlook's IMAP and SMTP, or Graph), so one sign-in could not serve
/// both anyway.
enum SignInPurpose: Sendable, Equatable {
    case mail, calendar
}

/// A provider Pocket is registered with. The registration (identifiers,
/// addresses, redirect, how the address is learned) is one per provider and
/// shared by both purposes; only the permissions differ.
enum SignInProviderKind: String, Sendable, CaseIterable, Codable {
    case google, microsoft, yandex

    /// The name on "Sign in with …".
    var name: String {
        switch self {
        case .google: "Google"
        case .microsoft: "Microsoft"
        case .yandex: "Yandex"
        }
    }

    /// The sign-in for `purpose` at this provider.
    func provider(for purpose: SignInPurpose) -> MailSignInProvider {
        switch purpose {
        case .mail: MailSignInProvider(kind: self, purpose: .mail, scopes: mailScopes)
        case .calendar: MailSignInProvider(kind: self, purpose: .calendar, scopes: calendarScopes)
        }
    }

    /// The providers this build can sign in with for `purpose`, in display
    /// order. One whose identifier is missing gets no button.
    static func available(for purpose: SignInPurpose) -> [SignInProviderKind] {
        allCases.filter { $0.provider(for: purpose).isSignInCapable }
    }
}

/// Everything Pocket needs to know about one provider's sign-in for one
/// purpose: who Pocket is there, where the pages and the token endpoint
/// are, which permissions it asks for, where the browser comes back to, and
/// how the account's address is learned. The identifiers drop in without
/// touching logic.
struct MailSignInProvider: Sendable, Equatable {
    /// Where the provider sends the browser back to. The listener always
    /// binds to the loopback interface; `host` is only what goes into the
    /// address, because providers match it literally.
    enum Redirect: Sendable, Equatable {
        /// A port picked for each attempt.
        case anyPort(host: String, path: String)
        /// A port registered with the provider, which matches it exactly.
        case fixedPort(host: String, port: UInt16, path: String)

        var host: String {
            switch self {
            case let .anyPort(host, _), let .fixedPort(host, _, _): host
            }
        }

        var path: String {
            switch self {
            case let .anyPort(_, path), let .fixedPort(_, _, path): path
            }
        }

        /// nil asks the system for a free port.
        var port: UInt16? {
            switch self {
            case .anyPort: nil
            case let .fixedPort(_, port, _): port
            }
        }
    }

    /// How Pocket learns the account's address.
    enum AddressSource: Sendable, Equatable {
        /// From the id_token the token endpoint returns: its `email` claim,
        /// else `preferred_username` (a work account's sign-in name, which
        /// is its address).
        case idToken
        /// From an account endpoint asked with the access key after the
        /// exchange: Yandex ID's `login.yandex.ru/info`, its
        /// `default_email` (needs the `login:email` permission).
        case userInfo(URL)
    }

    let kind: SignInProviderKind
    let purpose: SignInPurpose
    let name: String
    let clientID: String
    /// Google's, and Yandex's if renewal needs it; neither is confidential
    /// (see `MailSignInIdentifiers`).
    let clientSecret: String?
    let authorizationURL: URL
    let tokenURL: URL
    let scopes: [String]
    /// Provider-specific extras on the authorization address.
    let authorizationParameters: [String: String]
    let redirect: Redirect
    let addressSource: AddressSource

    /// Only a provider Pocket is registered with can sign anyone in; the
    /// setup screen hides the button otherwise.
    var isSignInCapable: Bool { !clientID.isEmpty }

    /// The same provider under another identifier, for tests and for a
    /// build that registers its own app.
    func withClientID(_ clientID: String, secret: String? = nil) -> MailSignInProvider {
        MailSignInProvider(
            kind: kind,
            purpose: purpose,
            name: name,
            clientID: clientID,
            clientSecret: secret ?? clientSecret,
            authorizationURL: authorizationURL,
            tokenURL: tokenURL,
            scopes: scopes,
            authorizationParameters: authorizationParameters,
            redirect: redirect,
            addressSource: addressSource
        )
    }
}

/// Mail sign-in, as before purposes existed.
extension MailSignInProvider {
    static let google = SignInProviderKind.google.provider(for: .mail)
    static let microsoft = SignInProviderKind.microsoft.provider(for: .mail)
    static let yandex = SignInProviderKind.yandex.provider(for: .mail)
}

// The provider rules below were checked against each provider's documentation
// on 2026-11-28. Calendar permissions are in `CalendarSignIn.swift`.
extension MailSignInProvider {
    /// The registration at `kind`, asking for `scopes`.
    ///
    /// Google, "OAuth 2.0 for iOS & Desktop Apps"
    /// (developers.google.com/identity/protocols/oauth2/native-app):
    /// - loopback redirect `http://127.0.0.1:<port>`, any port, no path;
    ///   Google advises the IP literal over `localhost` because of firewalls;
    /// - PKCE S256; the desktop client secret is optional on the code
    ///   exchange and on renewal, it is sent when present;
    /// - `openid email` puts the address into the id_token;
    /// - `access_type=offline` asks for a refresh key, `prompt=consent`
    ///   makes Google issue one again for a person who granted access before.
    ///   No `include_granted_scopes`: it would fold the other purpose's
    ///   permissions into this token;
    /// - a denial comes back as `error=access_denied`, a revoked or expired
    ///   refresh key as `invalid_grant`.
    ///
    /// Microsoft identity platform, "Redirect URI best practices"
    /// (learn.microsoft.com):
    /// - the `common` tenant takes personal and work accounts alike;
    /// - `offline_access` gives the refresh key, `openid email` the address.
    ///   `profile` is what puts `preferred_username` into the id_token, for
    ///   a work account whose token carries no `email`;
    /// - for `http://localhost` redirects the port is ignored when matching,
    ///   so `http://localhost` is registered and any port works. The port is
    ///   not ignored for `127.0.0.1`, hence `localhost` here. The listener
    ///   binds the whole loopback interface, so the browser finds it on
    ///   either IPv4 or IPv6;
    /// - Microsoft may hand out a new refresh key on renewal; the caller
    ///   keeps the newest.
    ///
    /// Yandex ID, "Getting an OAuth token: code" and "Refreshing an OAuth
    /// token" (yandex.com/dev/id/doc), and the notes on issue #114:
    /// - authorization at `oauth.yandex.com/authorize`, exchange at
    ///   `oauth.yandex.com/token`; with `code_verifier` the secret is not
    ///   needed. On renewal the secret is listed as optional; one is sent
    ///   if `MailSignInIdentifiers.yandexClientSecret` is filled in;
    /// - `redirect_uri` must match the app settings exactly (scheme, host,
    ///   port, path), so the port is fixed:
    ///   `http://127.0.0.1:47823/oauth/callback`;
    /// - `login:email` lets `login.yandex.ru/info?format=json` (header
    ///   `Authorization: OAuth <key>`) tell the address, `default_email`;
    /// - `force_confirm=yes` shows the consent page even to someone who
    ///   granted access before, so the right account can be picked;
    /// - renewal may hand out a new refresh key; `invalid_grant` means the
    ///   refresh key is dead, `unauthorized_client` that the app is
    ///   rejected or still waiting for moderation.
    init(kind: SignInProviderKind, purpose: SignInPurpose, scopes: [String]) {
        switch kind {
        case .google:
            let secret = MailSignInIdentifiers.googleClientSecret
            self.init(
                kind: kind,
                purpose: purpose,
                name: kind.name,
                clientID: MailSignInIdentifiers.googleClientID,
                clientSecret: secret.isEmpty ? nil : secret,
                authorizationURL: URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!,
                tokenURL: URL(string: "https://oauth2.googleapis.com/token")!,
                scopes: scopes,
                authorizationParameters: ["access_type": "offline", "prompt": "consent"],
                redirect: .anyPort(host: "127.0.0.1", path: "/"),
                addressSource: .idToken
            )
        case .microsoft:
            self.init(
                kind: kind,
                purpose: purpose,
                name: kind.name,
                clientID: MailSignInIdentifiers.microsoftClientID,
                clientSecret: nil,
                authorizationURL: URL(string: "https://login.microsoftonline.com/common/oauth2/v2.0/authorize")!,
                tokenURL: URL(string: "https://login.microsoftonline.com/common/oauth2/v2.0/token")!,
                scopes: scopes,
                authorizationParameters: ["prompt": "select_account"],
                redirect: .anyPort(host: "localhost", path: "/"),
                addressSource: .idToken
            )
        case .yandex:
            let secret = MailSignInIdentifiers.yandexClientSecret
            self.init(
                kind: kind,
                purpose: purpose,
                name: kind.name,
                clientID: MailSignInIdentifiers.yandexClientID,
                clientSecret: secret.isEmpty ? nil : secret,
                authorizationURL: URL(string: "https://oauth.yandex.com/authorize")!,
                tokenURL: URL(string: "https://oauth.yandex.com/token")!,
                scopes: scopes,
                authorizationParameters: ["force_confirm": "yes"],
                redirect: .fixedPort(host: "127.0.0.1", port: 47823, path: "/oauth/callback"),
                addressSource: .userInfo(URL(string: "https://login.yandex.ru/info?format=json")!)
            )
        }
    }
}

extension SignInProviderKind {
    /// What Mail asks for: IMAP and SMTP, and the address.
    ///
    /// - Google, "OAuth 2.0 for iOS & Desktop Apps": `https://mail.google.com/`
    ///   is the only permission that opens IMAP and SMTP.
    /// - Microsoft, "Authenticate an IMAP, POP or SMTP connection using
    ///   OAuth" (learn.microsoft.com): IMAP is
    ///   `https://outlook.office.com/IMAP.AccessAsUser.All`, SMTP is
    ///   `https://outlook.office.com/SMTP.Send`.
    /// - Yandex 360, "OAuth in Yandex Mail"
    ///   (yandex.ru/support/mail-business/web/security/oauth.html):
    ///   `mail:imap_full` (read and delete) and `mail:smtp`. IMAP and SMTP
    ///   take XOAUTH2 although IMAP does not list it among its
    ///   capabilities. A mailbox with mail-client access off answers
    ///   `NO [AUTHENTICATIONFAILED] ... Invalid credentials or IMAP is
    ///   disabled`.
    var mailScopes: [String] {
        switch self {
        case .google:
            ["https://mail.google.com/", "openid", "email"]
        case .microsoft:
            [
                "https://outlook.office.com/IMAP.AccessAsUser.All",
                "https://outlook.office.com/SMTP.Send",
                "offline_access",
                "openid",
                "email",
                "profile",
            ]
        case .yandex:
            ["mail:imap_full", "mail:smtp", "login:email"]
        }
    }
}

extension EmailProvider {
    /// The sign-in this mail provider offers; nil where only a password
    /// works (iCloud, a custom server).
    var signInProvider: MailSignInProvider? {
        switch self {
        case .gmail: .google
        case .outlook: .microsoft
        case .yandex: .yandex
        case .icloud, .custom: nil
        }
    }

    /// Who the person signs in with: "Google" for Gmail, "Microsoft" for
    /// Outlook; the provider's own title where there is no sign-in.
    var signInName: String { signInProvider?.name ?? title }
}
