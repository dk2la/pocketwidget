import Sparkle

/// Updates through Sparkle. Pocket checks the feed (`SUFeedURL` in
/// Info.plist) once a day and asks before installing; the status-bar menu can
/// check on demand. Settings for both live in `project.yml`.
///
/// While an update window is up the widget drops below it
/// (`UpdateWindowYield`).
///
/// Debug builds have no updater: an update would replace the build under
/// development with the released one.
@MainActor
final class AppUpdater {
    #if DEBUG
    /// Whether this build can update itself.
    let isAvailable = false

    func checkForUpdates() {}
    #else
    let isAvailable = true

    private let windowYield: UpdateWindowYield
    /// Sparkle keeps its user-driver delegate weakly; this is the strong reference.
    private let driverDelegate: UpdateDriverDelegate
    private let controller: SPUStandardUpdaterController

    init() {
        let windowYield = UpdateWindowYield(escapeKey: .live { $0 is FloatingPanel })
        self.windowYield = windowYield
        driverDelegate = UpdateDriverDelegate(windowYield: windowYield)
        controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: driverDelegate
        )
    }

    /// Asks the feed now and shows the answer, also when there is no update.
    func checkForUpdates() {
        // The "Checking…" window comes with no delegate callback before it.
        windowYield.windowWillShow()
        controller.checkForUpdates(nil)
    }
    #endif
}

#if !DEBUG
/// Forwards Sparkle's standard user driver callbacks to `UpdateWindowYield`.
/// Sparkle calls them on the main thread; the `@preconcurrency` conformance
/// checks that at run time.
@MainActor
private final class UpdateDriverDelegate: NSObject, @preconcurrency SPUStandardUserDriverDelegate {
    private let windowYield: UpdateWindowYield

    init(windowYield: UpdateWindowYield) {
        self.windowYield = windowYield
    }

    func standardUserDriverWillShowModalAlert() {
        windowYield.windowWillShow()
    }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool,
        forUpdate update: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        // False only when we take over showing scheduled updates, which
        // Pocket does not.
        guard handleShowingUpdate else { return }
        windowYield.windowWillShow()
    }

    func standardUserDriverWillFinishUpdateSession() {
        windowYield.sessionDidFinish()
    }
}
#endif
