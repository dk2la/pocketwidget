import AppKit
import ApplicationServices
import os

/// Performs voice control's steps: apps through NSWorkspace, everything in a
/// window through Accessibility, and synthesized input where Accessibility
/// does not take (web content, Chromium, Electron, apps that ignore AXValue).
///
/// Coordinates: AX frames and CGEvent locations are both global with the
/// origin at the primary screen's top-left and y growing down, so an AX
/// frame's center is a CGEvent position as is — no flipping.
///
/// Privacy: typed text is never logged, only its length.
@MainActor
final class VoiceActionPerformer: ActionPerforming {
    private let registry: AXElementRegistry
    private let installedApps: @MainActor () async -> [LaunchableApp]
    private let log = Logger(subsystem: "com.dk2la.pocket", category: "voice")
    private let eventSource = CGEventSource(stateID: .hidSystemState)

    /// Cursor glide before a synthesized click: ~250 ms at ~60 Hz.
    private static let glideSteps = 15
    private static let frameDelay: Duration = .milliseconds(16)

    init(registry: AXElementRegistry, installedApps: @escaping @MainActor () async -> [LaunchableApp]) {
        self.registry = registry
        self.installedApps = installedApps
    }

    /// Shares the reader's registry and installed-app list.
    convenience init(reader: AccessibilityScreenReader) {
        self.init(registry: reader.registry, installedApps: { [weak reader] in await reader?.installedApps() ?? [] })
    }

    func perform(_ action: VoiceAction) async -> Bool {
        switch action {
        case .launch(let app):
            return await launch(app)
        case .activate(let name):
            return await activate(name)
        case .quit(let name):
            return await quit(name)
        case .press(let element):
            guard trusted() else { return false }
            return await press(element)
        case .fill(let element, let text):
            guard trusted() else { return false }
            return await fill(element, text: text)
        case .type(let text):
            guard trusted() else { return false }
            log.info("Typing \(text.utf16.count) UTF-16 units into focus")
            return await typeText(text)
        case .key(let key):
            guard trusted() else { return false }
            postKey(ScreenElementRules.keyCode(for: key), flags: ScreenElementRules.usesCommand(key) ? .maskCommand : [])
            return true
        }
    }

    // MARK: - Apps

    private func launch(_ app: LaunchableApp) async -> Bool {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        do {
            let running = try await NSWorkspace.shared.openApplication(at: app.url, configuration: configuration)
            let pid = running.processIdentifier
            if await waitUntilFrontmost(pid: pid, timeout: .seconds(5)) { return true }
            log.info("Launched app did not come to front in time")
            return NSRunningApplication(processIdentifier: pid).map { !$0.isTerminated } ?? false
        } catch {
            log.error("Launch failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private func activate(_ name: String) async -> Bool {
        guard let app = Self.runningApp(named: name) else {
            if let installed = await installedApps().first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                return await launch(installed)
            }
            log.info("No running or installed app by that name")
            return false
        }
        if app.isHidden { app.unhide() }
        // macOS 14 activation is cooperative: Pocket yields, then asks.
        NSApp.yieldActivation(to: app)
        app.activate()
        if await waitUntilFrontmost(pid: app.processIdentifier, timeout: .milliseconds(1500)) { return true }
        // Opening the bundle again always brings it forward (and reopens a
        // window when it has none).
        guard let url = app.bundleURL else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        guard !Task.isCancelled else { return false }
        _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        return await waitUntilFrontmost(pid: app.processIdentifier, timeout: .seconds(2))
    }

    private func quit(_ name: String) async -> Bool {
        guard let app = Self.runningApp(named: name) else { return false }
        return app.terminate()
    }

    private static func runningApp(named name: String) -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { app in
            app.activationPolicy == .regular
                && app.localizedName?.caseInsensitiveCompare(name) == .orderedSame
        }
    }

    private func waitUntilFrontmost(pid: pid_t, timeout: Duration) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { return true }
            // Stopped (Esc): the sleep would throw at once and the loop spin.
            guard await pause(.milliseconds(100)) else { return false }
        }
        return NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
    }

    // MARK: - Elements

    /// AXPress first. Menu items fall back to AXPick, menus to AXShowMenu;
    /// rows and cells are also selected. When the element offers none of
    /// these, or the call errors, a visible synthesized click.
    private func press(_ target: ScreenElement) async -> Bool {
        guard let element = registry.element(for: target) else {
            log.info("Press: element \(target.id) is not in the current snapshot")
            return false
        }
        let actions = AXCall.actions(element)
        if target.role == "Row" || target.role == "Cell" {
            AXCall.set(element, kAXSelectedAttribute, kCFBooleanTrue)
        }
        if actions.contains(kAXPressAction), AXCall.perform(element, kAXPressAction) { return true }
        if target.role == "MenuItem", actions.contains(kAXPickAction), AXCall.perform(element, kAXPickAction) { return true }
        let menuRoles: Set<String> = ["MenuItem", "MenuBarItem", "PopUpButton", "MenuButton"]
        if menuRoles.contains(target.role), actions.contains(kAXShowMenuAction), AXCall.perform(element, kAXShowMenuAction) {
            return true
        }
        log.info("Press: no Accessibility action took for a \(target.role, privacy: .public), clicking")
        return await click(element, fallbackFrame: target.frame)
    }

    /// Sets the value through Accessibility and reads it back. Web content
    /// (Safari, Chromium, Electron) skips straight to typing: its AXValue may
    /// change the DOM without the page's own state noticing. When the value
    /// did not stick: click into the field, ⌘A, type.
    private func fill(_ target: ScreenElement, text: String) async -> Bool {
        guard let element = registry.element(for: target) else {
            log.info("Fill: element \(target.id) is not in the current snapshot")
            return false
        }
        AXCall.set(element, kAXFocusedAttribute, kCFBooleanTrue)
        if !Self.isInWebContent(element), AXCall.set(element, kAXValueAttribute, text as CFString) {
            guard await pause(.milliseconds(50)) else { return false }
            if AXCall.string(element, kAXValueAttribute) == text {
                log.info("Fill: set \(text.utf16.count) UTF-16 units through Accessibility")
                return true
            }
        }
        log.info("Fill: typing \(text.utf16.count) UTF-16 units instead")
        guard await click(element, fallbackFrame: target.frame), await pause(.milliseconds(80)) else { return false }
        postKey(ScreenElementRules.selectAllKeyCode, flags: .maskCommand) // ⌘A
        guard await pause(.milliseconds(30)) else { return false }
        return await typeText(text)
    }

    private static func isInWebContent(_ element: AXUIElement) -> Bool {
        var current: AXUIElement? = element
        for _ in 0..<40 {
            guard let node = current else { return false }
            if AXCall.string(node, kAXRoleAttribute) == "AXWebArea" { return true }
            current = AXCall.element(node, kAXParentAttribute)
        }
        return false
    }

    // MARK: - Synthesized input

    /// Glides the cursor to the element's center so the user sees where
    /// Pocket clicks, then clicks. False when the element has no on-screen frame.
    private func click(_ element: AXUIElement, fallbackFrame: CGRect) async -> Bool {
        let frame = AXCall.frame(of: element) ?? fallbackFrame
        guard frame.width >= 1, frame.height >= 1 else { return false }
        let target = CGPoint(x: frame.midX, y: frame.midY)
        let start = CGEvent(source: nil)?.location ?? target
        for point in ScreenElementRules.glidePath(from: start, to: target, steps: Self.glideSteps) {
            CGEvent(mouseEventSource: eventSource, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?
                .post(tap: .cghidEventTap)
            guard await pause(Self.frameDelay) else { return false }
        }
        CGWarpMouseCursorPosition(target)
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            guard let event = CGEvent(mouseEventSource: eventSource, mouseType: type, mouseCursorPosition: target, mouseButton: .left)
            else { return false }
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            event.flags = []
            event.post(tap: .cghidEventTap)
            // Never leaves the button down: the up follows even when stopped.
            if type == .leftMouseDown { _ = await pause(.milliseconds(40)) }
        }
        return true
    }

    /// Types into whatever has focus, a chunk of characters per key event.
    /// Flags are cleared so a still-held hotkey modifier can't turn letters
    /// into shortcuts. False when stopped partway.
    private func typeText(_ text: String) async -> Bool {
        for chunk in ScreenElementRules.typingChunks(text) {
            guard !Task.isCancelled else { return false }
            for keyDown in [true, false] {
                guard let event = CGEvent(keyboardEventSource: eventSource, virtualKey: 0, keyDown: keyDown) else { continue }
                event.flags = []
                chunk.withUnsafeBufferPointer { buffer in
                    event.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress)
                }
                event.post(tap: .cghidEventTap)
            }
            guard await pause(.milliseconds(10)) else { return false }
        }
        return true
    }

    /// Sleeps; false when the step was stopped (Esc), right away if it
    /// already was.
    private func pause(_ duration: Duration) async -> Bool {
        do {
            try await Task.sleep(for: duration)
            return true
        } catch {
            return false
        }
    }

    private func postKey(_ code: CGKeyCode, flags: CGEventFlags) {
        for keyDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: eventSource, virtualKey: code, keyDown: keyDown) else { continue }
            event.flags = flags
            event.post(tap: .cghidEventTap)
        }
    }

    private func trusted() -> Bool {
        if AXIsProcessTrusted() { return true }
        log.info("Accessibility is not granted; step skipped")
        return false
    }
}
