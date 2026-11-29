import AppKit
import Observation
import SwiftUI

/// The live event pill: a small glass window that slides out of the widget
/// strip towards the screen centre for a moment. A window of its own, so
/// the strip's window never resizes and the strip never moves. System
/// events are purely informational — the pill lets every click through. A
/// chat message is the exception: its pill takes a click (see
/// `LiveEvent.isInteractive`).
@MainActor
final class LiveEventPillController {
    static let pillSize = CGSize(width: 208, height: 36)
    /// A message needs room for a name and the start of its text.
    static let chatPillSize = CGSize(width: 288, height: 36)
    /// A pointer resting on a chat pill keeps it up; once it leaves, the
    /// pill still stays this long, so a glance away does not cost the click.
    private static let hoverGrace: Duration = .milliseconds(1500)

    /// Room around the pill inside its window for the slide, so the
    /// moving pill is never clipped by the window edge.
    fileprivate static let slideDistance: CGFloat = 14
    private static let hideDuration: Duration = .milliseconds(450)

    static func pillSize(for event: LiveEvent) -> CGSize {
        event.isInteractive ? chatPillSize : pillSize
    }

    private let panel = FloatingPanel()
    private let model = LiveEventPillModel()
    private var showTask: Task<Void, Never>?
    private var dismissTask: Task<Void, Never>?

    /// The pill of a chat message was clicked. The pill is already gone.
    var onChatActivated: ((ChatNotification) -> Void)?

    init(settings: AppSettings) {
        panel.ignoresMouseEvents = true
        model.onActivate = { [weak self] notification in
            self?.dismiss()
            self?.onChatActivated?(notification)
        }
        model.onHover = { [weak self] inside in self?.hoverChanged(inside) }
        let hostingView = PanelHostingView(rootView: LiveEventPillView(model: model, settings: settings))
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = .clear
        panel.contentView = hostingView.makeWindowContentView()
    }

    /// Shows `event` beside `strip` (Cocoa screen coordinates). A pill
    /// already on screen takes the new content in place and restarts its
    /// timer — a volume sweep updates, it does not flicker.
    func present(_ event: LiveEvent, strip: NSRect, edge: WidgetEdge, visibleFrame: NSRect) {
        showTask?.cancel()
        dismissTask?.cancel()
        let pill = WidgetGeometry.eventPillFrame(
            strip: strip, edge: edge, pillSize: Self.pillSize(for: event), visibleFrame: visibleFrame
        )
        panel.setFrame(pill.insetBy(dx: -Self.slideDistance, dy: -Self.slideDistance), display: true)
        panel.ignoresMouseEvents = !event.isInteractive
        if model.event == nil {
            // Size and order the window first; the slide runs on the next
            // tick, in a stable coordinate space.
            model.edge = edge
            panel.orderFrontRegardless()
            showTask = Task { [weak self] in
                guard !Task.isCancelled else { return }
                withAnimation(Theme.eventSpring) { self?.model.event = event }
            }
        } else {
            model.event = event
        }
        scheduleHide(after: event.displayDuration)
    }

    /// Gone at once — a panel opening or a drag starting owns the space.
    func dismiss() {
        showTask?.cancel()
        dismissTask?.cancel()
        withInstantTransaction { model.event = nil }
        panel.ignoresMouseEvents = true
        panel.orderOut(nil)
    }

    private func scheduleHide(after delay: Duration) {
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    /// Reading takes a moment: the pill waits while the pointer is on it.
    private func hoverChanged(_ inside: Bool) {
        guard let event = model.event, event.isInteractive else { return }
        if inside {
            dismissTask?.cancel()
        } else {
            scheduleHide(after: Self.hoverGrace)
        }
    }

    private func hide() {
        // The slide-back must not catch a click meant for what is below.
        panel.ignoresMouseEvents = true
        withAnimation(Theme.stateSpring) { model.event = nil }
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: Self.hideDuration)
            guard !Task.isCancelled else { return }
            self?.panel.orderOut(nil)
        }
    }

    private func withInstantTransaction(_ body: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, body)
    }
}

@MainActor
@Observable
private final class LiveEventPillModel {
    var event: LiveEvent?
    /// Dock edge at show time — the pill slides out from that side.
    var edge: WidgetEdge = .left
    @ObservationIgnored var onActivate: ((ChatNotification) -> Void)?
    @ObservationIgnored var onHover: ((Bool) -> Void)?
}

private struct LiveEventPillView: View {
    var model: LiveEventPillModel
    var settings: AppSettings

    @Environment(\.colorScheme) private var colorScheme
    @State private var hovered = false

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: WidgetMetrics.radius, style: .continuous)
    }

    var body: some View {
        ZStack {
            if let event = model.event {
                let size = LiveEventPillController.pillSize(for: event)
                LiveEventView(event: event)
                    .frame(width: size.width, height: size.height)
                    .background(GlassSurface(shape: shape, dark: settings.glassAppearance.resolvedDark(for: colorScheme)))
                    .overlay {
                        // Only a pill that takes a click answers the pointer.
                        shape.fill(Theme.textPrimary.opacity(event.isInteractive && hovered ? 0.08 : 0))
                            .allowsHitTesting(false)
                    }
                    .clipShape(shape)
                    .contentShape(shape)
                    .onHover { inside in
                        guard event.isInteractive else { return }
                        hovered = inside
                        model.onHover?(inside)
                    }
                    .onTapGesture {
                        if case .chatMessage(let notification) = event {
                            model.onActivate?(notification)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(event.isInteractive ? .isButton : [])
                    .accessibilityIdentifier("event.pill")
                    .transition(transition)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.12), value: hovered)
        // A pill taken away under the pointer never sees it leave.
        .onChange(of: model.event) { _, event in
            if event == nil { hovered = false }
        }
    }

    /// Out of the strip towards the centre; Reduce Motion keeps the fade
    /// and drops the movement.
    private var transition: AnyTransition {
        guard !Theme.reduceMotion else { return .opacity }
        let distance = LiveEventPillController.slideDistance
        let offset: CGSize = switch model.edge {
        case .left: CGSize(width: -distance, height: 0)
        case .right: CGSize(width: distance, height: 0)
        case .top: CGSize(width: 0, height: -distance)
        case .bottom: CGSize(width: 0, height: distance)
        }
        return .opacity.combined(with: .offset(offset))
    }
}
