import Foundation

/// What differs between messengers' web clients: where the page starts and
/// which hosts may load in the panel. Everything else — the page, its
/// lifecycle, the bridge, downloads — is the same for all of them.
struct WebClientProfile: Equatable, Sendable {
    /// A host the page may navigate to at the top level.
    struct HostRule: Equatable, Sendable {
        var host: String
        /// Also every subdomain: "slack.com" covers "acme.slack.com".
        var subdomains: Bool

        static func exact(_ host: String) -> HostRule { HostRule(host: host, subdomains: false) }
        static func domain(_ host: String) -> HostRule { HostRule(host: host, subdomains: true) }

        func matches(_ candidate: String) -> Bool {
            let candidate = candidate.lowercased()
            return candidate == host || (subdomains && candidate.hasSuffix("." + host))
        }
    }

    var messenger: Messenger
    var startURL: URL
    var hosts: [HostRule]
    /// The oldest Safari the messenger lets in; nil when any will do.
    var minimumSafari: Int?

    /// Single sign-on providers a workspace may send its users through.
    /// Sign-in walks the top-level page through them and back, so they load
    /// in the panel; a messenger that never redirects there does not list
    /// them.
    static let identityProviders: [HostRule] = [
        .exact("accounts.google.com"),
        .exact("accounts.youtube.com"),
        .exact("login.microsoftonline.com"),
        .exact("login.live.com"),
        .exact("appleid.apple.com"),
        .domain("okta.com"),
        .domain("oktapreview.com"),
        .domain("onelogin.com"),
        .domain("auth0.com"),
        .domain("duosecurity.com"),
        .domain("pingidentity.com"),
        .domain("pingone.com"),
        .domain("jumpcloud.com"),
        .exact("gitlab.com"),
    ]

    /// The profile of an account; nil for a Mattermost account without a
    /// usable server address.
    static func of(_ account: ChatAccount) -> WebClientProfile? {
        switch account.messenger {
        case .whatsapp:
            WebClientProfile(
                messenger: .whatsapp,
                startURL: URL(string: "https://web.whatsapp.com/")!,
                hosts: [.exact("web.whatsapp.com")],
                minimumSafari: nil
            )
        case .telegram:
            WebClientProfile(
                messenger: .telegram,
                // Web A over K: its app badge counts unread messages (K
                // counts chats), and its build is less than half K's size.
                startURL: URL(string: "https://web.telegram.org/a/")!,
                hosts: [.exact("web.telegram.org")],
                minimumSafari: nil
            )
        case .slack:
            WebClientProfile(
                messenger: .slack,
                startURL: URL(string: "https://app.slack.com/client")!,
                hosts: [.domain("slack.com")] + identityProviders,
                // Slack serves "browser not supported" (403) below Safari 26
                // and raises the bar twice a year; bump it when it does.
                minimumSafari: 26
            )
        case .mattermost:
            WebClientAccounts.server(of: account).flatMap { server in
                server.baseURL.host.map { host in
                    WebClientProfile(
                        messenger: .mattermost,
                        startURL: server.baseURL,
                        hosts: [.exact(host)] + identityProviders,
                        minimumSafari: nil
                    )
                }
            }
        }
    }

    /// Slack only: whether the page at `url` is still signing in. Its
    /// workspace lives under "app.slack.com/client/…"; anything else is a
    /// step of the sign-in, where the hint about Google applies.
    func isSigningIn(at url: URL?) -> Bool {
        guard messenger == .slack else { return false }
        guard let url else { return true }
        return !(url.host?.lowercased() == "app.slack.com" && url.path.hasPrefix("/client/"))
    }

    /// Whether `url` is one of the messenger's own pages (or its sign-in).
    /// Only https, except a Mattermost server the user added over http.
    func allows(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else { return false }
        guard hosts.contains(where: { $0.matches(host) }) else { return false }
        if scheme == "https" { return true }
        return scheme == "http" && startURL.scheme == "http" && host == startURL.host?.lowercased()
    }
}
