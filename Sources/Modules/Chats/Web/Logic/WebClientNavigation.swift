import Foundation

/// Where the page may go. The messenger's own pages (and its sign-in) load
/// in the panel; every other link the user follows out of it opens in the
/// default browser, and nothing else (a file, an app scheme) opens at all.
enum WebClientNavigation {
    /// Where the navigation would happen.
    enum Target {
        case mainFrame
        /// `target=_blank`, `window.open` — there is no frame yet.
        case newWindow
        case subframe
    }

    enum Decision: Equatable {
        case allow
        case openInBrowser
        case cancel
    }

    /// Schemes that make sense to hand to the system.
    private static let externalSchemes: Set<String> = ["http", "https", "mailto", "tel"]
    /// Schemes the page uses for its own documents.
    private static let internalSchemes: Set<String> = ["about", "blob"]

    static func decision(for url: URL?, target: Target, profile: WebClientProfile) -> Decision {
        if target == .subframe { return .allow }
        guard let url, let scheme = url.scheme?.lowercased() else {
            return target == .mainFrame ? .allow : .cancel
        }
        if target == .mainFrame {
            if profile.allows(url) { return .allow }
            if internalSchemes.contains(scheme) { return .allow }
        }
        return externalSchemes.contains(scheme) ? .openInBrowser : .cancel
    }
}

/// The browser identity the page sees. Messenger web clients sniff the user
/// agent and serve a "use a supported browser" page to anything without a
/// Safari token — which is what a bare WKWebView sends.
enum WebClientUserAgent {
    /// Appended to WebKit's own user agent (`applicationNameForUserAgent`),
    /// so the platform and engine parts stay what the system really runs.
    static var applicationName: String {
        applicationName(macOSMajor: ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
    }

    /// The name `profile`'s page gets, raised to the Safari it requires.
    static func applicationName(for profile: WebClientProfile) -> String {
        let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        return applicationName(macOSMajor: major, minimumSafari: profile.minimumSafari)
    }

    /// Safari's version follows the system's: 17 on macOS 14, 18 on 15, and
    /// the same number as the system from 26 on. A page that turns away
    /// older Safari (Slack answers 403 below 26) is told `minimumSafari` at
    /// least — the engine underneath is the system's either way.
    static func applicationName(macOSMajor: Int, minimumSafari: Int? = nil) -> String {
        let version: String = switch macOSMajor {
        case ..<15: "17.6"
        case 15: "18.6"
        default: "\(macOSMajor).0"
        }
        if let minimumSafari, (Int(version.prefix { $0 != "." }) ?? 0) < minimumSafari {
            return "Version/\(minimumSafari).0 Safari/605.1.15"
        }
        return "Version/\(version) Safari/605.1.15"
    }
}
