import AppKit
import Observation
import SwiftUI

/// What the voice capsule says.
enum VoiceCapsuleState: Equatable {
    /// Hotkey held: the live transcript.
    case listening
    /// Running: the current step on one line ("Opening Telegram").
    case working(String)
    /// A risky step waits for ⏎ / Esc.
    case confirming(String)
    /// The command ended; fades shortly after.
    case finished(String, Mood)
    /// Could not start (no key, no access, dictation busy); fades too.
    case notice(String)

    enum Mood: Equatable {
        case done
        case stopped
        case problem
    }
}

/// The voice capsule: a small glass oval by the cursor while a voice
/// command listens and runs. A window of its own that never takes focus
/// and lets every click through.
///
/// The window is sized once for the largest capsule and placed by the
/// cursor (`VoiceCapsuleGeometry`); the capsule grows inside it, pinned to
/// the corner nearest the cursor, so growing is a SwiftUI spring rather
/// than a window resize racing the layout.
@MainActor
final class VoiceCapsuleController {
    /// Widest capsule; past it the transcript wraps.
    static let maxWidth: CGFloat = 420
    /// Transcript lines shown at most; older ones scroll off the top.
    static let maxLines = 5
    /// Transparent margin around the capsule for its shadow and scale-in.
    static let inset: CGFloat = 18
    /// How long a finished command's line stays up.
    static let finishedHold: Duration = .seconds(4)
    /// Long enough to read where a command got stuck.
    static let problemHold: Duration = .seconds(8)
    private static let fadeDuration: Duration = .milliseconds(300)

    private let panel = FloatingPanel()
    private let model = VoiceCapsuleModel()
    private var hideTask: Task<Void, Never>?
    private var appearTask: Task<Void, Never>?

    init(settings: AppSettings, speech: SpeechCaptureService) {
        panel.ignoresMouseEvents = true
        let view = VoiceCapsuleView(model: model, settings: settings, speech: speech)
        let hostingView = PanelHostingView(rootView: view)
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = .clear
        panel.contentView = hostingView.makeWindowContentView()
    }

    var isVisible: Bool { model.state != nil }

    /// Shows `state`: by the cursor when the capsule is not up, in place
    /// otherwise.
    func show(_ state: VoiceCapsuleState) {
        hideTask?.cancel()
        hideTask = nil
        guard panel.isVisible, model.state != nil || appearTask != nil else {
            present(state)
            return
        }
        appearTask?.cancel()
        appearTask = nil
        withAnimation(Theme.stateSpring) { model.state = state }
    }

    /// Shows `state`, then fades after `hold`.
    func finish(_ state: VoiceCapsuleState, hold: Duration = VoiceCapsuleController.finishedHold) {
        show(state)
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: hold)
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        hideTask?.cancel()
        appearTask?.cancel()
        appearTask = nil
        withAnimation(.easeOut(duration: 0.25)) { model.state = nil }
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: Self.fadeDuration)
            guard !Task.isCancelled else { return }
            self?.panel.orderOut(nil)
        }
    }

    private func present(_ state: VoiceCapsuleState) {
        let cursor = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(cursor, $0.frame, false) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let placement = VoiceCapsuleGeometry.placement(
            cursor: cursor,
            panelSize: Self.panelSize,
            inset: Self.inset,
            visibleFrame: visible
        )
        model.growsRight = placement.growsRight
        model.growsDown = placement.growsDown
        withInstantTransaction { model.state = nil }
        panel.setFrame(placement.frame, display: true)
        panel.orderFrontRegardless()
        // Ordered and laid out first; the scale-in runs on the next tick.
        appearTask?.cancel()
        appearTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            withAnimation(Theme.eventSpring) { self?.model.state = state }
        }
    }

    /// The window: the largest capsule plus its margin.
    private static var panelSize: CGSize {
        CGSize(
            width: maxWidth + 2 * inset,
            height: VoiceCapsuleMetrics.maxHeight + 2 * inset
        )
    }

    private func withInstantTransaction(_ body: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, body)
    }
}

@MainActor
@Observable
final class VoiceCapsuleModel {
    var state: VoiceCapsuleState?
    /// Which corner of the window the capsule is pinned to — the one
    /// nearest the cursor.
    var growsRight = true
    var growsDown = true
}

/// Sizes the capsule's layout shares with its window.
enum VoiceCapsuleMetrics {
    static let horizontalPadding: CGFloat = 14
    static let verticalPadding: CGFloat = 9
    static let glyphWidth: CGFloat = 16
    static let spacing: CGFloat = 8
    /// One line of `Theme.bodyFont` (13 pt system).
    @MainActor static let lineHeight: CGFloat = ceil(
        NSLayoutManager().defaultLineHeight(for: .systemFont(ofSize: 13))
    )
    /// One-line capsule: a full oval.
    static let minHeight: CGFloat = 36

    /// Room the transcript has beside the glyph.
    @MainActor static var maxTextWidth: CGFloat {
        VoiceCapsuleController.maxWidth - 2 * horizontalPadding - glyphWidth - spacing
    }

    @MainActor static var maxTextHeight: CGFloat {
        lineHeight * CGFloat(VoiceCapsuleController.maxLines)
    }

    @MainActor static var maxHeight: CGFloat {
        max(minHeight, maxTextHeight + 2 * verticalPadding)
    }
}
