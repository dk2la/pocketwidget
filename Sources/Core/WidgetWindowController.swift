import AppKit
import OSLog
import SwiftUI

/// Owns the edge-docked widget window (widget display mode). Click-driven:
/// a panel opens on a click, never on hover. While one is open and
/// close-on-outside-click is on, a click elsewhere or the cursor leaving
/// the widget closes it.
@MainActor
final class WidgetWindowController: NSObject {
    /// The app's one widget; how module UI reaches it (`requestModule(_:)`).
    private(set) static weak var current: WidgetWindowController?

    private let panel = FloatingPanel()
    private let viewModel = WidgetViewModel()
    private let settings: AppSettings
    private let services: ModuleServices
    private var collapseTask: Task<Void, Never>?
    private var openTask: Task<Void, Never>?
    /// Cursor and window origin when the drag of the strip began.
    private var dragStart: (mouse: CGPoint, origin: CGPoint)?
    private var isDragging: Bool { dragStart != nil }
    /// Cursor and panel size when the drag of a resize grip began.
    private var resizeStart: (mouse: CGPoint, size: CGSize)?
    /// Mouse monitors active only while the panel is open and the
    /// close-on-outside-click setting is on.
    private let outsideClickMonitors = OutsideClickMonitors()
    /// Key focus belongs to Pocket while a module window is open, and goes
    /// back to the user's app when it closes.
    private lazy var focusKeeper = PanelFocusKeeper(panel: panel)
    /// Cursor watch, alive under the same conditions as the monitors.
    private var mouseWatch: MouseWatch?
    private var mouseCheckTask: Task<Void, Never>?
    /// Set while a minimize/restore is mid-flight: the settings write it
    /// makes would otherwise bounce back through settingsDidChange and
    /// stomp the running animation.
    private var isTogglingMinimize = false
    /// The lock screen was opened by itself for the current lock.
    private var didPresentLockScreen = false
    private let log = Logger(subsystem: "com.dk2la.pocket", category: "widget")
    private lazy var eventPill = LiveEventPillController(settings: settings)
    /// The minimum width the last expanded layout was made for (see
    /// `minimumPanelWidth(for:)`); a different need under an open panel
    /// means it has to be laid out again.
    private var appliedMinimumWidth: CGFloat?
    /// Fired once when the welcome tour ends — closed, or left for a module
    /// (a settings detour does not count until that panel closes too).
    var onTourClosed: (() -> Void)?

    init(settings: AppSettings, services: ModuleServices) {
        self.settings = settings
        self.services = services
        super.init()

        Self.current = self
        viewModel.controller = self
        viewModel.isMinimized = settings.widgetMinimized
        viewModel.isLocked = services.isLocked

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersDidChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        // No crossing is reported while a menu is open.
        NotificationCenter.default.addObserver(
            self, selector: #selector(checkMouse), name: NSMenu.didEndTrackingNotification, object: nil
        )

        attach()
        observe { [services] in
            _ = services.isLocked
            _ = services.access.isRefreshing
        } onChange: { [weak self] in
            self?.accessDidChange()
        }
        observe { [services, viewModel] in
            _ = viewModel.panelContent
            _ = services.chatsService.minimumPanelWidth
        } onChange: { [weak self] in
            self?.chatsDidChange()
        }
        setUpLiveEvents()
    }

    /// Calls `onChange` after each change of what `read` touches. Re-arms
    /// itself: Observation reports one change per registration.
    private func observe(_ read: @escaping @MainActor () -> Void, onChange: @escaping @MainActor () -> Void) {
        withObservationTracking(read) { [weak self] in
            Task { @MainActor in
                onChange()
                self?.observe(read, onChange: onChange)
            }
        }
    }

    // MARK: - Lock (Trial ended, License invalid…)

    /// Locking swaps the strip for one lock button and the panel for the
    /// lock screen; unlocking brings the modules back, no restart needed.
    private func accessDidChange() {
        let locked = services.isLocked
        if viewModel.isLocked != locked {
            log.info("locked -> \(locked, privacy: .public)")
            viewModel.isLocked = locked
            if !locked {
                closePanel()
            }
            if viewModel.selectedTab != nil {
                applyExpandedFrame()
            } else if collapseTask == nil, !isDragging {
                applyDockedFrame()
            }
        }
        // Show the lock screen once the verdict is final, so it is obvious
        // what to do next. While a refresh runs it may still be lifted.
        if locked, !services.access.isRefreshing, !didPresentLockScreen {
            // One chance per lock: if the widget is busy or rolled up now,
            // the lock button is there; never pop open later, unprompted.
            didPresentLockScreen = true
            if viewModel.selectedTab == nil, !viewModel.isMinimized,
               let tab = settings.orderedEnabledTabs.first {
                openPanel(tab)
            }
        }
        if !locked {
            didPresentLockScreen = false
        }
    }

    // MARK: - Chats

    /// Tells the Chats service when its panel is on screen, and lays the
    /// panel out again when its width need changes under it.
    private func chatsDidChange() {
        // Exactly while the widget shows the Chats module: not behind the
        // lock screen, not while the panel is closed.
        services.setChatsPanelVisible(viewModel.panelContent == .module(.chats))
        // A web client on screen (or leaving it) while the panel is open. A
        // panel on its way in or out is laid out by its own open/close.
        guard viewModel.selectedTab != nil, collapseTask == nil, !isDragging,
              minimumPanelWidth(for: viewModel.selectedTab) != appliedMinimumWidth else { return }
        applyExpandedFrame()
    }

    /// Another module asked for this one to come forward (the assistant
    /// handing a prefilled form to the calendar).
    func showModule(_ tab: ModuleTab) {
        guard settings.isEnabled(tab), !viewModel.isLocked else { return }
        if tab == .settings {
            openSettings()
            return
        }
        // The tour's own buttons hand over to a module: the tour is done.
        endTour()
        showPanel(tab)
    }

    /// Restores a minimized widget, then opens `tab` or switches the open
    /// panel to it in place.
    private func showPanel(_ tab: ModuleTab) {
        if viewModel.isMinimized {
            setMinimized(false)
        }
        if viewModel.selectedTab == nil {
            openPanel(tab)
        } else if viewModel.selectedTab != tab {
            switchPanel(to: tab)
        }
    }

    // MARK: - Minimize (⌃⌥H)

    /// Rolls the strip up into its first button (or back down). The window
    /// stays at full size for the length of the animation — it is
    /// transparent, so only the strip is visible shrinking — and is resized
    /// afterwards. Animating the window frame at the same time would race
    /// the SwiftUI animation and read as a slide.
    func setMinimized(_ minimized: Bool) {
        guard !isTogglingMinimize, viewModel.isMinimized != minimized else { return }
        guard let screen = currentScreen else { return }
        isTogglingMinimize = true
        defer { isTogglingMinimize = false }

        // The pill goes too: it sits beside the full strip, a rolled-up
        // strip would leave it floating off its end.
        interruptPanel()

        // Grow first / shrink last: the window must never be smaller than
        // the strip mid-animation or the content would be clipped.
        panel.setFrame(stripFrame(minimized: false, on: screen), display: true)
        withAnimation(Theme.stateSpring) {
            viewModel.setSelectedTab(nil)
            viewModel.isMinimized = minimized
            viewModel.stripFrame = CGRect(origin: .zero, size: stripFrame(minimized: minimized, on: screen).size)
            viewModel.panelFrame = .zero
        }
        endTour()
        if minimized {
            dockAfterCloseAnimation()
        }
        settings.widgetMinimized = minimized
        log.info("minimized -> \(minimized, privacy: .public)")
    }

    /// Something else takes over — a drag, a minimize, a display change:
    /// whatever the panel or the pill was in the middle of ends at once.
    private func interruptPanel() {
        openTask?.cancel()
        collapseTask?.cancel()
        collapseTask = nil
        stopAutoClose()
        focusKeeper.moduleClosed()
        eventPill.dismiss()
    }

    /// Shrinks the window to the strip only after the close animation has
    /// finished, otherwise it would clip the panel mid-flight.
    private func dockAfterCloseAnimation() {
        collapseTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(WidgetMetrics.windowCollapseDelayMilliseconds))
            guard !Task.isCancelled, let self else { return }
            self.collapseTask = nil
            self.applyDockedFrame()
        }
    }

    private func stripFrame(minimized: Bool, on screen: NSScreen) -> NSRect {
        WidgetGeometry.stripFrame(
            edge: settings.widgetEdge,
            offset: settings.widgetOffset,
            iconCount: iconCount,
            minimized: minimized,
            in: screen.visibleFrame
        )
    }

    // MARK: - Outside click (close-on-click-away)

    /// `opening` is the tab of a panel that is selected a tick later.
    private func installOutsideClickMonitors(opening tab: ModuleTab? = nil) {
        stopAutoClose()
        let content = WidgetPanelContent.resolve(
            selectedTab: tab ?? viewModel.selectedTab,
            showsTour: viewModel.showsTour,
            locked: viewModel.isLocked
        )
        guard content?.autoCloses(closeOnOutsideClick: settings.closeOnOutsideClick) ?? false else { return }
        outsideClickMonitors.install(
            isOutside: { [weak self] event in self.map { event.window !== $0.panel } ?? false },
            onClick: { [weak self] in
                // A file picker of ours is up: clicks in it, or on the way
                // to it, are not clicks away.
                guard !PanelHold.shared.isHeld else { return }
                self?.closePanel()
            }
        )
        mouseWatch = MouseWatch()
        checkMouse()
    }

    private func stopAutoClose() {
        outsideClickMonitors.remove()
        mouseCheckTask?.cancel()
        mouseCheckTask = nil
        mouseWatch = nil
    }

    /// Leaving the widget closes the panel too — once the cursor has been
    /// over it (a panel opened by a hotkey or another module must not shut
    /// before the user gets there), and only after a grace period, so an
    /// overshoot past the edge does not count.
    @MainActor
    private struct MouseWatch {
        var hasBeenInside = false
        var outsideSince: ContinuousClock.Instant?
        /// The holds begun by then (see `PanelHold.count`).
        var holds = PanelHold.shared.count
    }

    /// The cursor crossed the window's edge. A cursor that leaves was
    /// inside, whatever the last look saw.
    private func mouseCrossed(inside: Bool) {
        guard mouseWatch != nil else { return }
        if !inside, !PanelHold.shared.isHeld {
            mouseWatch = MouseWatch(hasBeenInside: true)
        }
        checkMouse()
    }

    /// One look at the cursor, and when to look next: often only while it
    /// is on its way out. Crossings report themselves; the slow look finds
    /// one macOS did not report (another window lay over the edge).
    @objc private func checkMouse() {
        guard var watch = mouseWatch else { return }
        var next = Self.mouseRestingPoll
        if PanelHold.shared.isHeld || watch.holds != PanelHold.shared.count {
            // Held open (see PanelHold). Afterwards the cursor has to come
            // back before leaving counts again, or the panel would shut the
            // moment a picker closes.
            watch = MouseWatch()
        }
        if !PanelHold.shared.isHeld, containsMouse {
            watch = MouseWatch(hasBeenInside: true)
            // In the slack around the window: no crossing is left to come.
            if !panel.frame.contains(NSEvent.mouseLocation) { next = Self.mouseLeavePoll }
        } else if watch.hasBeenInside {
            next = Self.mouseLeavePoll
            let now = ContinuousClock.now
            let since = watch.outsideSince ?? now
            watch.outsideSince = mayCloseOnLeave ? since : nil
            if watch.outsideSince != nil, now - since >= Self.mouseLeaveGrace {
                closePanel()
                return
            }
        }
        mouseWatch = watch
        mouseCheckTask?.cancel()
        mouseCheckTask = Task { [weak self] in
            try? await Task.sleep(for: next, tolerance: next / 4)
            guard !Task.isCancelled else { return }
            self?.checkMouse()
        }
    }

    private static let mouseRestingPoll: Duration = .seconds(1)
    private static let mouseLeavePoll: Duration = .milliseconds(100)
    private static let mouseLeaveGrace: Duration = .milliseconds(400)
    /// Slack around the window, so the cursor riding its edge still counts.
    private static let mouseLeaveSlack: CGFloat = 8

    private var containsMouse: Bool {
        panel.frame
            .insetBy(dx: -Self.mouseLeaveSlack, dy: -Self.mouseLeaveSlack)
            .contains(NSEvent.mouseLocation)
    }

    /// Not mid-gesture (a grip drag or a text selection may run past the
    /// window), and nothing of the panel's own floats outside it — a
    /// sheet, a menu, a popover.
    private var mayCloseOnLeave: Bool {
        NSEvent.pressedMouseButtons == 0 && panel.attachedSheet == nil && !panel.hasOwnPopupWindow
    }

    /// Settings changed (tabs, panel size, placement, material) — re-derive the
    /// layout. Frames are idempotent, so over-calling is harmless.
    func settingsDidChange() {
        // Our own minimize writes land here; the animation owns the frames.
        guard !isTogglingMinimize else { return }
        // Minimize may have been flipped by the hotkey or another surface.
        if settings.widgetMinimized != viewModel.isMinimized {
            setMinimized(settings.widgetMinimized)
            return
        }
        // The open tab may have been disabled — fall back to the first
        // enabled one (there is always at least one).
        if let tab = viewModel.selectedTab, !settings.isEnabled(tab),
           let first = settings.orderedEnabledTabs.first {
            switchPanel(to: first)
        }
        // The pin toggle can change while a panel is open.
        if viewModel.selectedTab != nil {
            installOutsideClickMonitors()
        }
        guard !isDragging else { return }
        viewModel.edge = settings.widgetEdge
        if viewModel.selectedTab != nil {
            applyExpandedFrame()
        } else if collapseTask == nil {
            applyDockedFrame()
        }
    }

    // MARK: - Window lifecycle

    private func attach() {
        viewModel.edge = settings.widgetEdge

        let rootView = WidgetRootView(
            viewModel: viewModel,
            services: services,
            settings: settings
        )
        let hostingView = PanelHostingView(rootView: rootView)
        hostingView.onMouseCrossing = { [weak self] inside in self?.mouseCrossed(inside: inside) }
        panel.contentView = hostingView.makeWindowContentView()

        applyDockedFrame()
        panel.orderFrontRegardless()
        log.info("attached edge=\(self.settings.widgetEdge.rawValue, privacy: .public) offset=\(self.settings.widgetOffset, privacy: .public)")
    }

    @objc private func screenParametersDidChange() {
        // The strip stays on its saved display; if that one is gone it
        // moves to the built-in screen, same edge and offset.
        settings.refreshStripDisplay()
        interruptPanel()
        withoutAnimation {
            viewModel.setSelectedTab(nil)
        }
        applyDockedFrame()
        // The tour was opened deliberately and is read: it comes back on
        // the new layout. A settings detour does not.
        if viewModel.showsTour, currentScreen != nil {
            viewModel.cameFromOnboarding = false
            openPanel(.settings)
        } else {
            endTour()
        }
    }

    // MARK: - Panel open/close

    func toggleTab(_ tab: ModuleTab) {
        log.info("tab -> \(tab.rawValue, privacy: .public)")
        if viewModel.showsTour {
            // A strip icon while the tour is up ends it: Settings shows in
            // place, any other module switches in.
            endTour()
            if viewModel.selectedTab == tab {
                installOutsideClickMonitors()
            } else {
                switchPanel(to: tab)
            }
            return
        }
        if viewModel.selectedTab != tab {
            endTour()
        }
        if viewModel.isMinimized {
            // The lone visible button unfolds the widget and opens itself.
            setMinimized(false)
            openPanel(tab)
            return
        }
        if viewModel.selectedTab == tab {
            closePanel()
        } else if viewModel.selectedTab != nil {
            switchPanel(to: tab)
        } else {
            openPanel(tab)
        }
    }

    private func openPanel(_ tab: ModuleTab) {
        guard currentScreen != nil, !viewModel.isMinimized else { return }
        collapseTask?.cancel()
        collapseTask = nil
        eventPill.dismiss()
        // Two-phase: grow the window silently first (the
        // strip's local frame shifts in the same tick, so it does not move
        // on screen), animate the panel in on the next tick once the
        // window's coordinate space is stable.
        applyExpandedFrame(for: tab)
        // Take key now, without activating the app: keys typed before the
        // first click inside must not reach the app behind.
        focusKeeper.moduleOpened()
        openTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            self?.viewModel.setSelectedTab(tab)
        }
        installOutsideClickMonitors(opening: tab)
    }

    /// Another panel while one is open: switched in place. The window is
    /// re-laid out first, as Settings has a size of its own.
    private func switchPanel(to tab: ModuleTab) {
        applyExpandedFrame(for: tab)
        viewModel.setSelectedTab(tab)
        focusKeeper.moduleOpened()
        installOutsideClickMonitors()
    }

    func closePanel() {
        guard viewModel.selectedTab != nil else { return }
        stopAutoClose()
        openTask?.cancel()
        focusKeeper.moduleClosed()
        viewModel.setSelectedTab(nil)
        endTour()
        dockAfterCloseAnimation()
    }

    // MARK: - Dragging

    /// Reads the global cursor: the window moves mid-drag, so
    /// gesture-local coordinates would feed back. The grips do the same.
    func dragChanged() {
        let now = NSEvent.mouseLocation
        guard let start = dragStart else {
            // Drag takes over: the panel snaps shut, the strip follows the
            // cursor. The collapsed frame equals the strip's current spot,
            // so there is no visual jump.
            interruptPanel()
            withoutAnimation {
                viewModel.setSelectedTab(nil)
            }
            endTour()
            applyDockedFrame()
            dragStart = (now, panel.frame.origin)
            return
        }
        panel.setFrameOrigin(CGPoint(
            x: start.origin.x + (now.x - start.mouse.x),
            y: start.origin.y + (now.y - start.mouse.y)
        ))
    }

    func dragEnded() {
        dragStart = nil

        let mouse = NSEvent.mouseLocation
        let dropScreen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? panel.screen ?? currentScreen
        guard let dropScreen else { return }

        let placement = WidgetGeometry.nearestPlacement(for: panel.frame, in: dropScreen.visibleFrame)
        log.info("snap edge=\(placement.edge.rawValue, privacy: .public) offset=\(placement.offset, privacy: .public)")
        viewModel.edge = placement.edge
        // The drop display is saved with the edge and offset; the panel
        // size limits follow it from here.
        settings.setWidgetPlacement(
            screen: dropScreen,
            edge: placement.edge,
            offset: placement.offset
        )
        applyDockedFrame(animated: true)
    }

    // MARK: - Frames

    private var iconCount: Int {
        // Locked, the strip holds the lock button alone.
        viewModel.isLocked ? 1 : max(settings.orderedEnabledTabs.count, 1)
    }

    /// The display the strip is on (see `AppSettings.stripScreen`).
    private var currentScreen: NSScreen? {
        settings.stripScreen
    }

    /// The window's resting frame — the strip alone, sized for the current
    /// (possibly minimized) icon set.
    private func applyDockedFrame(animated: Bool = false) {
        guard let screen = currentScreen else { return }
        let strip = stripFrame(minimized: viewModel.isMinimized, on: screen)
        panel.setFrame(strip, display: true, animate: animated)
        // The window IS the strip here, so its local rect is the origin. Set
        // it without an implicit animation: the window frame already moved,
        // and animating the content on top of that reads as a slide.
        withoutAnimation {
            viewModel.stripFrame = CGRect(origin: .zero, size: strip.size)
            viewModel.panelFrame = .zero
        }
    }

    /// Lays the window out for `tab`'s panel — the open one by default; an
    /// opening panel passes its tab, as it is selected a tick later.
    private func applyExpandedFrame(for tab: ModuleTab? = nil) {
        guard let screen = currentScreen else { return }
        let tab = tab ?? viewModel.selectedTab
        let size = settings.panelSize(for: tab)
        let minimum = minimumPanelWidth(for: tab)
        appliedMinimumWidth = minimum
        applyLayout(WidgetGeometry.expandedLayout(
            edge: settings.widgetEdge,
            offset: settings.widgetOffset,
            iconCount: iconCount,
            panelSize: CGSize(
                // The saved width itself is left alone; a module that needs
                // more room only borrows it while it is on screen.
                width: WidgetGeometry.panelWidth(saved: size.width, minimum: minimum, screenFrame: screen.frame),
                height: min(size.height, screen.visibleFrame.height - 2 * WidgetMetrics.edgeInset)
            ),
            in: screen.visibleFrame
        ))
    }

    /// The width `tab`'s panel needs at least: a messenger's web client breaks
    /// below ~700pt. Locked, the lock screen takes the module's slot and its
    /// usual size.
    private func minimumPanelWidth(for tab: ModuleTab?) -> CGFloat? {
        guard tab == .chats, !viewModel.isLocked else { return nil }
        return services.chatsService.minimumPanelWidth.map { CGFloat($0) }
    }

    // MARK: - Panel resize

    /// The grips resize whichever size the open panel uses.
    func resizeChanged(_ axis: Axis) {
        let tab = viewModel.selectedTab
        var size = settings.panelSize(for: tab)
        let minimum = minimumPanelWidth(for: tab)
        let mouse = NSEvent.mouseLocation
        guard let start = resizeStart else {
            // The width starts from the one on screen.
            let width = WidgetGeometry.panelWidth(saved: size.width, minimum: minimum, screenFrame: currentScreen?.frame)
            resizeStart = (mouse, CGSize(width: width, height: size.height))
            return
        }
        switch axis {
        case .horizontal:
            // The grip sits on the panel's outer edge; on a right-docked
            // widget the panel grows leftwards, so the axis flips. Under a
            // module's minimum (a messenger page) a drag narrower than it is
            // ignored, so it cannot overwrite the saved width for nothing.
            let sign: CGFloat = settings.widgetEdge == .right ? -1 : 1
            guard let width = WidgetGeometry.draggedPanelWidth(
                start: start.size.width,
                delta: sign * (mouse.x - start.mouse.x),
                minimum: minimum
            ) else { return }
            size.width = width
        case .vertical:
            // Side docks keep the panel centered on the strip, so both ends
            // move by half the height change — double the delta to keep the
            // dragged bottom edge under the cursor. Top/bottom docks grow
            // one-way, 1:1, from the edge away from the strip.
            let up = mouse.y - start.mouse.y
            let growth = switch settings.widgetEdge {
            case .bottom: up
            case .top: -up
            case .left, .right: -2 * up
            }
            size.height = start.size.height + growth
        }
        settings.setPanelSize(size, for: tab)
    }

    func resizeEnded() {
        resizeStart = nil
        let size = settings.panelSize(for: viewModel.selectedTab)
        log.info("panel size -> \(Int(size.width), privacy: .public)x\(Int(size.height), privacy: .public)")
    }

    private func applyLayout(_ layout: WidgetGeometry.ExpandedLayout) {
        panel.setFrame(layout.window, display: true)
        // Both rects are window-local and shift the instant the window grows.
        // Animating them would slide the strip across the new window — the
        // "flying in from nowhere" effect. The panel's own transition plays
        // on the next tick, when setSelectedTab lands.
        withoutAnimation {
            viewModel.stripFrame = layout.stripLocal
            viewModel.panelFrame = layout.panelLocal
        }
    }
}

// MARK: - Live events

/// The widget owns the event subscriptions; the pill shows them beside the
/// strip.
extension WidgetWindowController {
    fileprivate func setUpLiveEvents() {
        let handler: (LiveEvent) -> Void = { [weak self] event in self?.presentEvent(event) }
        services.powerMonitor.onEvent = handler
        services.audioMonitor.onEvent = handler
        services.timerService.onFinished = { [weak self] in self?.presentEvent(.timerFinished) }
        services.playbookRunner.onFinished = { [weak self] playbook, _ in
            self?.presentEvent(.playbookRan(name: playbook.name))
        }
        services.onChatNotification = { [weak self] notification in
            self?.presentEvent(.chatMessage(notification))
        }
        eventPill.onChatActivated = { [weak self] notification in
            self?.openChat(from: notification)
        }
    }

    /// A click on a chat message's pill: the Chats panel opens on that
    /// account's page, switching messenger and account if it has to. The pill is
    /// already gone.
    private func openChat(from notification: ChatNotification) {
        // The pill may outlive a lock or a switched-off module by a moment.
        guard !viewModel.isLocked, settings.isEnabled(.chats) else { return }
        let chats = services.chatsService
        // The account may have been removed since the message came.
        let accountID = notification.target.accountID
        guard chats.accounts.contains(where: { $0.id == accountID }) else { return }
        // Choosing the account first, synchronously, lets the panel open at
        // the width its messenger needs instead of being stretched a tick
        // later.
        chats.open(notification.target)
        showPanel(.chats)
    }

    /// Slides the event pill out of the strip, unless the gate says skip.
    /// `closingPanel` (demo sample buttons, which sit in a panel) shuts an
    /// open panel first and shows the event once it is gone.
    func presentEvent(_ event: LiveEvent, closingPanel: Bool = false) {
        if closingPanel, viewModel.selectedTab != nil {
            closePanel()
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(WidgetMetrics.windowCollapseDelayMilliseconds))
                self?.presentEvent(event)
            }
            return
        }
        guard LiveEventGate.shouldShow(
            event,
            panelOpen: viewModel.selectedTab != nil,
            locked: viewModel.isLocked,
            minimized: viewModel.isMinimized,
            chatsEnabled: settings.isEnabled(.chats)
        ), !isDragging, let screen = currentScreen else { return }
        log.info("event \(String(describing: event), privacy: .public)")
        eventPill.present(
            event,
            strip: stripFrame(minimized: viewModel.isMinimized, on: screen),
            edge: settings.widgetEdge,
            visibleFrame: screen.visibleFrame
        )
    }
}

// MARK: - Settings and the welcome tour

extension WidgetWindowController {
    /// The one way into Settings: ⌃⌥M, the menu bar menu, deep links from
    /// modules (`requestSettings(page:)`), `--settings`. Locked, it opens
    /// the lock screen in the lock button's slot instead — Settings is no
    /// way around the lock; the lock screen takes the License key.
    func openSettings(page: SettingsView.Page? = nil) {
        if let page {
            viewModel.settingsPage.page = page
        }
        if viewModel.panelContent == .tour {
            // Leaving the tour for a settings page is a detour: Settings
            // leads with "‹ Back" to the same tour page.
            viewModel.showsTour = false
            viewModel.cameFromOnboarding = true
            installOutsideClickMonitors()
            return
        }
        // A detour going on to another page stays one; any other way in
        // starts Settings afresh.
        if !(viewModel.panelContent == .settings && viewModel.cameFromOnboarding) {
            endTour()
        }
        showPanel(WidgetPanelContent.settingsSlot(
            locked: viewModel.isLocked,
            firstTab: settings.orderedEnabledTabs.first
        ))
    }

    /// ⌃⌥M: closes Settings (or the tour, or the lock screen) like a second
    /// click on its icon; over a module or a closed widget, opens Settings.
    func toggleSettings() {
        if WidgetPanelContent.hotkeyCloses(viewModel.panelContent) {
            closePanel()
        } else {
            openSettings()
        }
    }

    /// The welcome tour, in the Settings slot. `resume` comes back to the
    /// page a settings detour left; otherwise it starts at the first page.
    func openOnboarding(resume: Bool = false) {
        // Locked, the tour is no way around the lock either: the lock
        // screen opens in the lock button's slot, as for Settings.
        guard !viewModel.isLocked else {
            openSettings()
            return
        }
        if !resume {
            viewModel.onboardingStep = .welcome
        }
        viewModel.cameFromOnboarding = false
        viewModel.showsTour = true
        if viewModel.selectedTab == .settings {
            // Tour ⇄ Settings swap in place; the tour must not close on a
            // click away.
            installOutsideClickMonitors()
        } else {
            showPanel(.settings)
        }
    }

    /// The tour (or its settings detour) is over: clear it and tell the
    /// app once.
    private func endTour() {
        guard viewModel.showsTour || viewModel.cameFromOnboarding else { return }
        viewModel.showsTour = false
        viewModel.cameFromOnboarding = false
        log.info("tour closed")
        onTourClosed?()
    }
}
