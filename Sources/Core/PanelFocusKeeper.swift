import AppKit

/// Keeps key focus on the widget panel while a module window is open (see
/// `PanelFocus`). Event-driven: window and app notifications plus a global
/// mouse-down monitor, never a poll of the mouse.
@MainActor
final class PanelFocusKeeper {
    private unowned let panel: FloatingPanel
    private var focus = PanelFocus()
    private var windowObservers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var outsideClicks: Any?
    private var checkTask: Task<Void, Never>?
    /// When a window of Pocket's other than the panel last closed.
    private var lastOwnWindowClose: ContinuousClock.Instant?

    /// Key status moves before the global monitor reports the click that
    /// moved it; wait this long so a click in another app is seen first.
    private static let settle: Duration = .milliseconds(150)
    /// Pocket activates itself for a file picker; when that closes, macOS
    /// may hand activation back to the previous app. That is no move of the
    /// user's.
    private static let handoffWindow: Duration = .milliseconds(500)

    init(panel: FloatingPanel) {
        self.panel = panel
    }

    /// A module window opened, or another one switched in.
    func moduleOpened() {
        if !focus.isModuleOpen { startWatching() }
        perform(focus.moduleOpened())
    }

    func moduleClosed() {
        // Stop first: giving key up below makes the panel resign key, which
        // must not count as a key move to answer.
        stopWatching()
        perform(focus.moduleClosed())
        // Closed in a way that never told us it was open: still no focus.
        panel.allowsKeyFocus = false
    }

    private func perform(_ action: PanelFocus.Action) {
        switch action {
        case .none:
            break
        case .takeKey:
            panel.allowsKeyFocus = true
            panel.makeKey()
        case .giveUpKey:
            panel.allowsKeyFocus = false
            // A file picker made Pocket the active app: hand activation
            // back, so the menu bar and keys return to the user's app.
            if NSApp.isActive {
                NSApp.deactivate()
                return
            }
            guard panel.isKeyWindow else { return }
            // `resignKey()` only reports a change, it does not make one.
            // Ordering the key panel out lets the window server hand key
            // back to the active app — the one the user was in, since the
            // panel never activates Pocket. Back in front at once, so the
            // strip stays put.
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
    }

    private func startWatching() {
        let center = NotificationCenter.default
        windowObservers.append(center.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: panel, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.focus.panelBecameKey() }
        })
        // Any window of Pocket's — the panel, a popover, a picker, a dialog.
        windowObservers.append(center.addObserver(
            forName: NSWindow.didResignKeyNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleCheck() }
        })
        windowObservers.append(center.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: .main
        ) { [weak self] note in
            let closed = (note.object as AnyObject?).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                guard let self, closed != ObjectIdentifier(self.panel) else { return }
                self.lastOwnWindowClose = .now
                self.scheduleCheck()
            }
        })
        workspaceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                if let closed = self.lastOwnWindowClose, .now - closed < Self.handoffWindow { return }
                self.focus.userWentElsewhere()
            }
        })
        // Global = mouse-downs delivered to other apps only.
        outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.focus.userWentElsewhere() }
        }
    }

    private func stopWatching() {
        checkTask?.cancel()
        checkTask = nil
        lastOwnWindowClose = nil
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers.removeAll()
        workspaceObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        workspaceObservers.removeAll()
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        outsideClicks = nil
    }

    private func scheduleCheck() {
        checkTask?.cancel()
        checkTask = Task { [weak self] in
            try? await Task.sleep(for: Self.settle)
            guard !Task.isCancelled, let self else { return }
            let ownWindowIsKey = NSApp.keyWindow.map { $0 !== self.panel && $0.isVisible } ?? false
            self.perform(self.focus.keyMoved(panelIsKey: self.panel.isKeyWindow, ownWindowIsKey: ownWindowIsKey))
        }
    }
}
