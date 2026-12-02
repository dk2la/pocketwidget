import SwiftUI

/// Root of the widget window: an edge-docked ornament (icon capsule) plus,
/// when a module is open, its glass window beside it. Both are positioned by
/// the controller in window-local coordinates. V3: visionOS glass material,
/// circular cells, solid-white selected state.
struct WidgetRootView: View {
    var viewModel: WidgetViewModel
    var services: ModuleServices
    var settings: AppSettings

    @Environment(\.colorScheme) private var colorScheme

    private var stripShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: WidgetMetrics.radius, style: .continuous)
    }

    private var panelShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Theme.windowRadius, style: .continuous)
    }

    private var darkGlass: Bool {
        settings.glassAppearance.resolvedDark(for: colorScheme)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let tab = viewModel.selectedTab {
                panel(for: tab)
                    .frame(width: viewModel.panelFrame.width, height: viewModel.panelFrame.height)
                    .offset(x: viewModel.panelFrame.minX, y: viewModel.panelFrame.minY)
                    .transition(panelTransition)
            }
            strip
                .frame(width: viewModel.stripFrame.width, height: viewModel.stripFrame.height)
                .offset(x: viewModel.stripFrame.minX, y: viewModel.stripFrame.minY)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(Theme.stateSpring, value: viewModel.selectedTab)
        // Tour ⇄ Settings swaps in place, same slot and size.
        .animation(Theme.stateSpring, value: viewModel.showsTour)
        .animation(Theme.stateSpring, value: viewModel.edge)
    }

    /// The panel grows out of the side that faces the strip.
    private var panelAnchor: UnitPoint {
        switch viewModel.edge {
        case .left: .leading
        case .right: .trailing
        case .top: .top
        case .bottom: .bottom
        }
    }

    /// Asymmetric on purpose: opening earns the scale-in, closing is the
    /// user already done — a plain fade gets out of the way faster. Reduce
    /// Motion drops the positional scale entirely.
    private var panelTransition: AnyTransition {
        Theme.reduceMotion
            ? .opacity
            : .asymmetric(
                insertion: .opacity.combined(with: .scale(scale: 0.94, anchor: panelAnchor)),
                removal: .opacity
            )
    }

    // MARK: - Ornament strip

    private var strip: some View {
        GlassSurface(shape: stripShape, dark: darkGlass)
            .solidHitArea(stripShape)
            .overlay { stripContent }
            .clipShape(stripShape)
            .contentShape(stripShape)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("widget.strip")
            .gesture(dragGesture)
            // Minimized: a click on the dots brings the icons back. The drag
            // gesture keeps priority, so moving the widget still works.
            .onTapGesture {
                if viewModel.isMinimized { viewModel.onRestore?() }
            }
            .help(viewModel.isMinimized ? L10n.t(.setHideWidget) : "")
            .contextMenu {
                Button(L10n.t(.menuSettings)) {
                    requestSettings()
                }
                Button(L10n.t(.obTour)) {
                    requestOnboarding()
                }
                Divider()
                Button(L10n.t(.menuQuit)) {
                    NSApplication.shared.terminate(nil)
                }
            }
    }

    /// Minimized keeps the grip only — same view identity, so the strip
    /// shrinks around the dots instead of being swapped for another shape.
    private var stripContent: some View {
        let layout = viewModel.edge.isVertical
            ? AnyLayout(VStackLayout(spacing: WidgetMetrics.spacing))
            : AnyLayout(HStackLayout(spacing: WidgetMetrics.spacing))
        return layout {
            gripDots
            if viewModel.isLocked {
                lockButton
            }
            ForEach(visibleTabs) { tab in
                RailIconButton(
                    tab: tab,
                    isActive: viewModel.panelContent?.highlightedTab == tab,
                    showsBadge: UnreadDot.shows(
                        for: tab,
                        emailUnread: services.emailService.unreadCount,
                        // Summing every chat is for the one icon that shows it.
                        chatsUnread: tab == .chats ? services.chatsService.totalUnread : 0
                    ),
                    liveBadge: liveBadge(for: tab)
                ) {
                    viewModel.onTabTapped?(tab)
                }
            }
        }
        .padding(viewModel.edge.isVertical ? .vertical : .horizontal, WidgetMetrics.endPadding)
    }

    /// Badges ride on the icons, so a minimized strip shows only the first
    /// icon's badge and never a floating one.
    private func liveBadge(for tab: ModuleTab) -> IconBadge? {
        let timer = services.timerService
        let track = services.mediaCenter.track
        return IconBadge.badge(
            for: tab,
            enabled: settings.enabledTabs.contains(tab),
            timer: .init(isRunning: timer.isRunning, remaining: timer.remaining, duration: timer.duration),
            playback: track.map { $0.isPlaying ? .playing : .paused } ?? .none
        )
    }

    /// Minimized the strip keeps its first module button — the widget still
    /// reads as itself, and that one button unfolds it.
    private var visibleTabs: [ModuleTab] {
        if viewModel.isLocked { return [] }
        let tabs = settings.orderedEnabledTabs
        return viewModel.isMinimized ? Array(tabs.prefix(1)) : tabs
    }

    /// Locked, the strip's one button opens the lock screen. It rides the
    /// first module's panel slot, so opening and closing work as usual.
    private var lockButton: some View {
        Button {
            if let tab = settings.orderedEnabledTabs.first {
                viewModel.onTabTapped?(tab)
            }
        } label: {
            Image(systemName: "lock.fill")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: WidgetMetrics.cell, height: WidgetMetrics.cell)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .help(L10n.t(.licLockedTooltip))
    }

    /// Drag handle at the strip's leading end. Dots run across the strip's
    /// axis, like a hardware grip.
    private var gripDots: some View {
        let layout = viewModel.edge.isVertical
            ? AnyLayout(HStackLayout(spacing: 3))
            : AnyLayout(VStackLayout(spacing: 3))
        return layout {
            ForEach(0..<3, id: \.self) { _ in
                Circle()
                    .fill(Theme.textPrimary.opacity(0.4))
                    .frame(width: 3, height: 3)
            }
        }
        .frame(
            width: viewModel.edge.isVertical ? WidgetMetrics.cell : WidgetMetrics.gripSize,
            height: viewModel.edge.isVertical ? WidgetMetrics.gripSize : WidgetMetrics.cell
        )
        .contentShape(Rectangle())
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { _ in viewModel.onDragChanged?() }
            .onEnded { _ in viewModel.onDragEnded?() }
    }

    // MARK: - Panel window

    private func panel(for tab: ModuleTab) -> some View {
        GlassSurface(shape: panelShape, dark: darkGlass)
            .solidHitArea(panelShape)
            .overlay {
                switch viewModel.panelContent ?? .module(tab) {
                case .lockScreen:
                    LockScreenView(access: services.access)
                case .tour:
                    tourContent
                case .settings:
                    settingsContent
                case .module(let module):
                    VStack(spacing: 0) {
                        PanelHeaderView(tab: module, services: services) {
                            viewModel.onClose?()
                        }
                        ModuleContentView(tab: module, services: services)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(.horizontal, Theme.panelInset)
                            .padding(.top, Theme.panelInset)
                            .padding(.bottom, 10)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("panel.module.\(module.rawValue)")
                }
            }
            .clipShape(panelShape)
            .overlay(alignment: widthGripAlignment) { widthGrip }
            .overlay(alignment: heightGripAlignment) { heightGrip }
    }

    /// The Settings module: the settings pages with their own title, so no
    /// module header — just a close button in the corner.
    private var settingsContent: some View {
        SettingsView(
            settings: settings,
            services: services,
            pageSelection: viewModel.settingsPage,
            // A detour out of the tour (connecting an account) keeps the
            // way back to the page it left.
            onBack: viewModel.cameFromOnboarding ? { viewModel.onResumeOnboarding?() } : nil
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) {
            GlassCloseButton {
                viewModel.onClose?()
            }
            .keyboardShortcut(.cancelAction)
            .padding(.top, 18)
            .padding(.trailing, 18)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("panel.settings")
    }

    /// The welcome tour, in the Settings slot and at its size.
    private var tourContent: some View {
        @Bindable var viewModel = viewModel
        return OnboardingView(
            step: $viewModel.onboardingStep,
            services: services,
            settings: settings
        ) {
            viewModel.onClose?()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transition(.opacity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("panel.tour")
    }

    /// Each grip lives on an edge facing away from the strip — a side the
    /// panel actually grows toward.
    private var widthGripAlignment: Alignment {
        viewModel.edge == .right ? .leading : .trailing
    }

    private var heightGripAlignment: Alignment {
        viewModel.edge == .bottom ? .top : .bottom
    }

    private var widthGrip: some View {
        resizeGrip(vertical: true) { viewModel.onResizeChanged?() } ended: { viewModel.onResizeEnded?() }
    }

    private var heightGrip: some View {
        resizeGrip(vertical: false) { viewModel.onHeightResizeChanged?() } ended: { viewModel.onHeightResizeEnded?() }
    }

    /// A 3×34 bar in a 14pt hit strip along one panel edge; `vertical` is
    /// the width grip on a side edge.
    private func resizeGrip(
        vertical: Bool,
        changed: @escaping () -> Void,
        ended: @escaping () -> Void
    ) -> some View {
        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
            .fill(Theme.textPrimary.opacity(0.22))
            .frame(width: vertical ? 3 : 34, height: vertical ? 34 : 3)
            .frame(width: vertical ? 14 : nil, height: vertical ? nil : 14)
            .frame(maxWidth: vertical ? nil : .infinity, maxHeight: vertical ? .infinity : nil)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { _ in changed() }
                    .onEnded { _ in ended() }
            )
            .accessibilityElement()
            .accessibilityIdentifier(vertical ? "panel.grip.width" : "panel.grip.height")
            .onHover { inside in
                if inside {
                    (vertical ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).push()
                } else {
                    NSCursor.pop()
                }
            }
    }

    /// One rail cell. A struct, not a builder func — hover feedback needs
    /// its own state per cell.
    private struct RailIconButton: View {
        let tab: ModuleTab
        let isActive: Bool
        let showsBadge: Bool
        var liveBadge: IconBadge?
        let action: () -> Void

        @State private var hovered = false

        var body: some View {
            let cellShape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            Button(action: action) {
                Image(systemName: tab.icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isActive ? Theme.accent : Theme.textSecondary)
                    .offset(y: liveBadge == nil ? 0 : -IconBadgeView.glyphLift)
                    .frame(width: WidgetMetrics.cell, height: WidgetMetrics.cell)
                    .background(
                        cellShape.fill(isActive ? Theme.accentWash : hovered ? Theme.raisedFill : .clear)
                    )
                    .overlay(alignment: .topTrailing) {
                        if showsBadge {
                            Circle()
                                .fill(Theme.critical)
                                .frame(width: 5, height: 5)
                                .padding(6)
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if let liveBadge { IconBadgeView(badge: liveBadge) }
                    }
                    .contentShape(cellShape)
            }
            .buttonStyle(PressableStyle())
            .onHover { hovered = $0 }
            .animation(.easeOut(duration: 0.15), value: hovered)
            // Eight abstract glyphs need names — the system tooltip is free.
            .help(tab.title)
            .accessibilityIdentifier("strip.icon.\(tab.rawValue)")
        }
    }
}
