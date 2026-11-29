import Foundation

/// Who gets the microphone, for voice messages. Only the messenger's own
/// page (not a sign-in provider it walks through), only while it is on
/// screen, and only with the user's macOS access. The camera never: calls
/// are out of scope.
///
/// Each recording asks again — WebKit's per-request decision — and the
/// page lets go of the microphone when the recording ends (`WebClientPage`).
enum WebClientMicrophone {
    /// What the page asks for (`WKMediaCaptureType`).
    enum Kind: Equatable, Sendable {
        case microphone
        case camera
        case cameraAndMicrophone
    }

    /// The page's origin that asks (`WKSecurityOrigin`).
    struct Origin: Equatable, Sendable {
        var scheme: String
        var host: String
    }

    /// macOS microphone access for Pocket.
    enum SystemAccess: Equatable, Sendable {
        case authorized
        case notDetermined
        case denied
    }

    enum Decision: Equatable, Sendable {
        case grant
        case deny
        /// Grant if macOS access is given when asked now.
        case askSystem
    }

    static func decision(
        kind: Kind,
        origin: Origin,
        profile: WebClientProfile,
        isOnScreen: Bool,
        systemAccess: SystemAccess
    ) -> Decision {
        guard kind == .microphone, isOnScreen, isOwnPage(origin, of: profile) else { return .deny }
        return switch systemAccess {
        case .authorized: .grant
        case .notDetermined: .askSystem
        case .denied: .deny
        }
    }

    /// The messenger's own hosts, without the sign-in providers.
    private static func isOwnPage(_ origin: Origin, of profile: WebClientProfile) -> Bool {
        let host = origin.host.lowercased()
        guard !WebClientProfile.identityProviders.contains(where: { $0.matches(host) }),
              let url = URL(string: "\(origin.scheme.lowercased())://\(host)/")
        else { return false }
        return profile.allows(url)
    }
}
