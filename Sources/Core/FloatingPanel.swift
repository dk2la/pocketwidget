import AppKit
import SwiftUI

/// Borderless non-activating panel shared by the widget, the event pill and
/// the permission guide: above the menu bar, on all Spaces, visible over
/// fullscreen apps.
final class FloatingPanel: NSPanel {
    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isMovable = false
        isFloatingPanel = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        // Must come after `isFloatingPanel`, which silently resets the level
        // to `.floating` — otherwise the panel ends up below menu bar icons.
        level = PanelHold.level(yielding: PanelHold.shared.isYielding)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(holdYieldDidChange),
            name: PanelHold.yieldDidChange,
            object: PanelHold.shared
        )
    }

    /// Off for a panel that keeps a level of its own (the permission guide
    /// floats over System Settings and must stay there).
    var yieldsToSystemWindows = true

    /// A window Pocket raised — a picker, a consent dialog, System
    /// Settings — must show above the panel; afterwards the panel is back
    /// over everything.
    @objc private func holdYieldDidChange() {
        guard yieldsToSystemWindows else { return }
        level = PanelHold.level(yielding: PanelHold.shared.isYielding)
    }

    /// Text input (Notes editor, Email reply, Assistant composer) needs key
    /// status. `.nonactivatingPanel` + key gives Spotlight-style typing: the
    /// panel becomes key without activating the app. `PanelFocusKeeper` sets
    /// this only while a module window is open.
    var allowsKeyFocus = false

    override var canBecomeKey: Bool { allowsKeyFocus }
    override var canBecomeMain: Bool { false }

    /// LSUIElement apps have no main menu, so ⌘C/⌘V/⌘A/⌘Z resolve to
    /// nothing. Route the standard editing selectors to the responder chain.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else {
            return super.performKeyEquivalent(with: event)
        }
        let selector: Selector? = switch event.charactersIgnoringModifiers {
        case "x": #selector(NSText.cut(_:))
        case "c": #selector(NSText.copy(_:))
        case "v": #selector(NSText.paste(_:))
        case "a": #selector(NSText.selectAll(_:))
        case "z": Selector(("undo:"))
        default: nil
        }
        if let selector, NSApp.sendAction(selector, to: nil, from: self) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    /// By default macOS keeps windows out of the menu bar territory — the
    /// controllers place the panel themselves (a strip docked to the top
    /// edge sits right under the menu bar), so opt out of that constraint.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    /// A menu, popover or child window of this panel is on screen — it may
    /// extend past the panel, and interacting with it is not "outside".
    var hasOwnPopupWindow: Bool {
        NSApp.windows.contains { window in
            window !== self && window.isVisible
                && (window.parent === self || window.sheetParent === self
                    || window.className.contains("Popup") || window.className.contains("Popover")
                    || window.className.contains("Menu"))
        }
    }
}

/// Global + local mouse-down monitors that report clicks outside a panel.
/// Global = clicks in other apps; local = clicks in our own windows, where
/// `isOutside` decides. Mouse monitors need no permissions.
@MainActor
final class OutsideClickMonitors {
    private var monitors: [Any] = []

    func install(isOutside: @escaping (NSEvent) -> Bool, onClick: @escaping () -> Void) {
        remove()
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { _ in onClick() }) {
            monitors.append(global)
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: mask) { event in
            if isOutside(event) { onClick() }
            return event
        }
        if let local { monitors.append(local) }
    }

    func remove() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }
}

/// Keeps key focus on the widget panel while a module window is open (see
/// `PanelFocus`). Event-driven: window and app notifications plus a global
/// mouse-down monitor, never a poll of the mouse.
@MainActor
final class PanelFocusKeeper {
    private unowned let panel: FloatingPanel
    private var focus = PanelFocus()
    private var observers: [NSObjectProtocol] = []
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

    func moduleOpened() {
        if !focus.isModuleOpen { startWatching() }
        perform(focus.moduleOpened())
    }

    func moduleClosed() {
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
        observers.append(center.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: panel, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.focus.panelBecameKey() }
        })
        // Any window of Pocket's — the panel, a popover, a picker, a dialog.
        observers.append(center.addObserver(
            forName: NSWindow.didResignKeyNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleCheck() }
        })
        observers.append(center.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: .main
        ) { [weak self] note in
            let closedPanel = note.object as? NSWindow === self?.panel
            MainActor.assumeIsolated {
                guard let self, !closedPanel else { return }
                self.lastOwnWindowClose = .now
                self.scheduleCheck()
            }
        })
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(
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
        observers.forEach { observer in
            NotificationCenter.default.removeObserver(observer)
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        observers.removeAll()
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        outsideClicks = nil
    }

    private func scheduleCheck() {
        checkTask?.cancel()
        checkTask = Task { [weak self] in
            try? await Task.sleep(for: Self.settle)
            guard !Task.isCancelled, let self else { return }
            let keyWindow = NSApp.keyWindow
            let ownWindowIsKey = keyWindow.map { $0 !== self.panel && $0.isVisible } ?? false
            self.perform(self.focus.keyReleased(panelIsKey: self.panel.isKeyWindow, ownWindowIsKey: ownWindowIsKey))
        }
    }
}

extension View {
    /// Every click on `shape` stays in Pocket, gaps and padding included;
    /// outside it (rounded corners, shadow) clicks still pass through.
    func solidHitArea(_ shape: some Shape) -> some View {
        background(shape.fill(Color.black.opacity(PanelHitArea.backingOpacity)))
    }
}
