import AppKit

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
