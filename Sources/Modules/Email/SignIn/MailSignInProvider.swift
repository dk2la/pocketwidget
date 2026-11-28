import Foundation

/// Everything Pocket needs to know about one provider's sign-in: who Pocket
/// is there, where the pages and the token endpoint are, which permissions
/// it asks for, where the browser comes back to, and how the mailbox address
/// is learned. One value per provider, so the identifiers drop in without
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

    /// How Pocket learns the mailbox address.
    enum AddressSource: Sendable, Equatable {
        /// From the id_token the token endpoint returns: its `email` claim,
        /// else `preferred_username` (a work account's sign-in name, which
        /// is its address).
        case idToken
        /// The provider will not say, so the caller supplies the address as
        /// the login hint and it is taken as given.
        case loginHint
    }

    let name: String
    let clientID: String
    /// Only Google has one, and it is not confidential (see
    /// `MailSignInIdentifiers`).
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

// The provider rules below were checked against each provider's documentation
// on 2026-11-28.
extension MailSignInProvider {
    /// Google, "OAuth 2.0 for iOS & Desktop Apps"
    /// (developers.google.com/identity/protocols/oauth2/native-app):
    /// - loopback redirect `http://127.0.0.1:<port>`, any port, no path;
    ///   Google advises the IP literal over `localhost` because of firewalls;
    /// - PKCE S256; the desktop client secret is optional on the code
    ///   exchange and on renewal, it is sent when present;
    /// - `https://mail.google.com/` is the only permission that opens IMAP
    ///   and SMTP; `openid email` puts the address into the id_token;
    /// - `access_type=offline` asks for a refresh key, `prompt=consent`
    ///   makes Google issue one again for a person who granted access before;
    /// - a denial comes back as `error=access_denied`, a revoked or expired
    ///   refresh key as `invalid_grant`.
    static let google = MailSignInProvider(
        name: "Google",
        clientID: MailSignInIdentifiers.googleClientID,
        clientSecret: MailSignInIdentifiers.googleClientSecret.isEmpty ? nil : MailSignInIdentifiers.googleClientSecret,
        authorizationURL: URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!,
        tokenURL: URL(string: "https://oauth2.googleapis.com/token")!,
        scopes: ["https://mail.google.com/", "openid", "email"],
        authorizationParameters: ["access_type": "offline", "prompt": "consent"],
        redirect: .anyPort(host: "127.0.0.1", path: "/"),
        addressSource: .idToken
    )

    /// Microsoft identity platform: "Authenticate an IMAP, POP or SMTP
    /// connection using OAuth" and "Redirect URI best practices"
    /// (learn.microsoft.com):
    /// - the `common` tenant takes personal and work accounts alike;
    /// - IMAP is `https://outlook.office.com/IMAP.AccessAsUser.All`, SMTP is
    ///   `https://outlook.office.com/SMTP.Send`; `offline_access` gives the
    ///   refresh key, `openid email` the address. `profile` is what puts
    ///   `preferred_username` into the id_token, for a work account whose
    ///   token carries no `email`;
    /// - for `http://localhost` redirects the port is ignored when matching,
    ///   so `http://localhost` is registered and any port works. The port is
    ///   not ignored for `127.0.0.1`, hence `localhost` here. The listener
    ///   binds the whole loopback interface, so the browser finds it on
    ///   either IPv4 or IPv6;
    /// - Microsoft may hand out a new refresh key on renewal; the caller
    ///   keeps the newest.
    static let microsoft = MailSignInProvider(
        name: "Microsoft",
        clientID: MailSignInIdentifiers.microsoftClientID,
        clientSecret: nil,
        authorizationURL: URL(string: "https://login.microsoftonline.com/common/oauth2/v2.0/authorize")!,
        tokenURL: URL(string: "https://login.microsoftonline.com/common/oauth2/v2.0/token")!,
        scopes: [
            "https://outlook.office.com/IMAP.AccessAsUser.All",
            "https://outlook.office.com/SMTP.Send",
            "offline_access",
            "openid",
            "email",
            "profile",
        ],
        authorizationParameters: ["prompt": "select_account"],
        redirect: .anyPort(host: "localhost", path: "/"),
        addressSource: .idToken
    )

    /// Yandex ID, "Getting an OAuth token: code"
    /// (yandex.com/dev/id/doc/en/codes/code-url), and the owner's notes on
    /// issue #114:
    /// - authorization at `oauth.yandex.com/authorize`, exchange at
    ///   `oauth.yandex.com/token`; with `code_verifier` the secret is not
    ///   needed. Whether renewal works without it is not stated;
    /// - `redirect_uri` must match the app settings exactly, so the port is
    ///   fixed: `http://127.0.0.1:47823/oauth/callback`;
    /// - mail permissions need an "API access" app, which cannot get the
    ///   `login` group, so the address is supplied by the caller;
    /// - the permission names are not in the docs; `mail:imap_full` and
    ///   `mail:smtp` are the names in use, to be checked on the registered
    ///   app's page;
    /// - `unauthorized_client` means the app is rejected or still waiting
    ///   for moderation.
    static let yandex = MailSignInProvider(
        name: "Yandex",
        clientID: MailSignInIdentifiers.yandexClientID,
        clientSecret: nil,
        authorizationURL: URL(string: "https://oauth.yandex.com/authorize")!,
        tokenURL: URL(string: "https://oauth.yandex.com/token")!,
        scopes: ["mail:imap_full", "mail:smtp"],
        authorizationParameters: ["force_confirm": "yes"],
        redirect: .fixedPort(host: "127.0.0.1", port: 47823, path: "/oauth/callback"),
        addressSource: .loginHint
    )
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
}
