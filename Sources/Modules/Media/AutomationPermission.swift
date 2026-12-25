import CoreServices

/// Apple Events (Automation) permission towards a target app.
enum AutomationPermission {
    enum Status {
        case granted
        case denied
        /// Not asked yet, target not running, or the check failed.
        case undetermined
    }

    /// `asking` shows the consent dialog if the user has not answered yet —
    /// for when the user picked a player; otherwise it appears on the first
    /// real AppleScript call. Round-trips to the target and may block: call
    /// it off the main thread.
    static func status(towardsBundleID bundleID: String, asking: Bool = false) -> Status {
        var address = AEAddressDesc()
        guard AECreateDesc(typeApplicationBundleID, bundleID, bundleID.utf8.count, &address) == noErr else {
            return .undetermined
        }
        defer { AEDisposeDesc(&address) }

        switch AEDeterminePermissionToAutomateTarget(&address, typeWildCard, typeWildCard, asking) {
        case noErr:
            return .granted
        case OSStatus(errAEEventNotPermitted): // the user declined automation
            return .denied
        default:
            return .undetermined
        }
    }
}
