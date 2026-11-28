import AppKit

/// Keeps update windows above the widget. While an update session shows
/// anything (checking, an update found, "up to date", an error, download
/// and install progress), the widget yields to it, as it does for file
/// pickers and consent dialogs; once the session finishes it comes back on
/// top.
///
/// Sparkle-free: `AppUpdater` forwards Sparkle's user-driver callbacks here.
/// Repeated shows in one session share one yield, and a session that never
/// reports finishing is released by the `PanelHold` timeout.
@MainActor
final class UpdateWindowYield {
    private let hold: PanelHold
    private let timeout: Duration
    private let activate: @MainActor () -> Void
    private let escapeKey: EscapeKeyMonitor
    private var current: PanelHold.Yield?
    private var watchingEscape = false

    /// Longer than a consent dialog's: a download and install, or release
    /// notes left open, can outlast five minutes. Still a safety net for a
    /// session that never reports finishing.
    static let sessionTimeout: Duration = .seconds(30 * 60)

    /// `activate` brings Pocket forward so the update window becomes key and
    /// takes Esc and Return. `escapeKey` is watched from the first show until
    /// the session finishes.
    init(
        hold: PanelHold = .shared,
        timeout: Duration = UpdateWindowYield.sessionTimeout,
        activate: @escaping @MainActor () -> Void = { NSApp.activate(ignoringOtherApps: true) },
        escapeKey: EscapeKeyMonitor = .off
    ) {
        self.hold = hold
        self.timeout = timeout
        self.activate = activate
        self.escapeKey = escapeKey
    }

    /// An update window is about to show.
    func windowWillShow() {
        // A yield the timeout already ended no longer lowers the widget.
        if current.map(hold.isOpen) != true {
            current = hold.beginYield(timeout: timeout)
        }
        if !watchingEscape {
            escapeKey.install()
            watchingEscape = true
        }
        activate()
    }

    /// The update session ended; every window it showed is gone.
    func sessionDidFinish() {
        if let current {
            hold.end(current)
            self.current = nil
        }
        if watchingEscape {
            escapeKey.remove()
            watchingEscape = false
        }
    }
}
