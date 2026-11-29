import SwiftUI

/// The capsule itself: a glyph and one line — or, while listening, the
/// transcript growing wider up to the capsule's width, then taller up to
/// five lines, after which the oldest lines slide off the top.
struct VoiceCapsuleView: View {
    var model: VoiceCapsuleModel
    var settings: AppSettings
    var speech: SpeechCaptureService

    @Environment(\.colorScheme) private var colorScheme

    private typealias Metrics = VoiceCapsuleMetrics

    private var alignment: Alignment {
        switch (model.growsRight, model.growsDown) {
        case (true, true): .topLeading
        case (false, true): .topTrailing
        case (true, false): .bottomLeading
        case (false, false): .bottomTrailing
        }
    }

    private var anchor: UnitPoint {
        switch (model.growsRight, model.growsDown) {
        case (true, true): .topLeading
        case (false, true): .topTrailing
        case (true, false): .bottomLeading
        case (false, false): .bottomTrailing
        }
    }

    var body: some View {
        ZStack(alignment: alignment) {
            if let state = model.state {
                capsule(state)
                    .transition(transition)
            }
        }
        .padding(VoiceCapsuleController.inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
        .allowsHitTesting(false)
    }

    private var transition: AnyTransition {
        Theme.reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.88, anchor: anchor))
    }

    private func capsule(_ state: VoiceCapsuleState) -> some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.minHeight / 2, style: .continuous)
        return HStack(alignment: .center, spacing: Metrics.spacing) {
            glyph(state)
                .frame(width: Metrics.glyphWidth)
            content(state)
        }
        .padding(.horizontal, Metrics.horizontalPadding)
        .padding(.vertical, Metrics.verticalPadding)
        .frame(minHeight: Metrics.minHeight)
        .background(GlassSurface(shape: shape, dark: settings.glassAppearance.resolvedDark(for: colorScheme)))
        .clipShape(shape)
        .shadow(color: .black.opacity(0.28), radius: 10, y: 4)
        .fixedSize()
        .animation(.easeOut(duration: 0.18), value: speech.transcript)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("voice.capsule")
    }

    @ViewBuilder
    private func glyph(_ state: VoiceCapsuleState) -> some View {
        switch state {
        case .listening:
            Image(systemName: "mic.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .symbolEffect(.pulse, isActive: !Theme.reduceMotion)
        case .working:
            VoiceActivityIndicator()
        case .confirming:
            Image(systemName: "questionmark.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.selection)
        case .finished(_, let mood):
            Image(systemName: icon(for: mood))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(color(for: mood))
        case .notice:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
        }
    }

    @ViewBuilder
    private func content(_ state: VoiceCapsuleState) -> some View {
        switch state {
        case .listening:
            transcript
        case .working(let step):
            line(step, color: Theme.textPrimary, lines: 1)
        case .confirming(let prompt):
            HStack(spacing: 8) {
                line(prompt, color: Theme.textPrimary, lines: 1)
                HStack(spacing: 4) {
                    KeyCap(symbol: "⏎")
                    Text("/")
                        .font(Theme.subFont)
                        .foregroundStyle(Theme.textTertiary)
                    KeyCap(symbol: "Esc")
                }
                .fixedSize()
            }
        case .finished(let summary, _):
            line(summary, color: Theme.textPrimary, lines: 2)
        case .notice(let message):
            line(message, color: Theme.textSecondary, lines: 2)
        }
    }

    @ViewBuilder
    private var transcript: some View {
        let text = speech.transcript
        if text.isEmpty {
            line(L10n.t(.speechListening), color: Theme.textTertiary, lines: 1)
        } else {
            VoiceTranscriptClamp(maxWidth: Metrics.maxTextWidth, maxHeight: Metrics.maxTextHeight) {
                Text(text)
                    .font(Theme.bodyFont)
                    .foregroundStyle(Theme.textPrimary)
            }
        }
    }

    private func line(_ text: String, color: Color, lines: Int) -> some View {
        VoiceTranscriptClamp(maxWidth: Metrics.maxTextWidth, maxHeight: .infinity) {
            Text(text)
                .font(Theme.bodyFont)
                .foregroundStyle(color)
                .lineLimit(lines)
                .truncationMode(.tail)
        }
    }

    private func icon(for mood: VoiceCapsuleState.Mood) -> String {
        switch mood {
        case .done: "checkmark.circle.fill"
        case .stopped: "stop.circle.fill"
        case .problem: "exclamationmark.triangle.fill"
        }
    }

    private func color(for mood: VoiceCapsuleState.Mood) -> Color {
        switch mood {
        case .done: Theme.accent
        case .stopped: Theme.textSecondary
        case .problem: Theme.selection
        }
    }
}

/// Text that is as wide as it needs up to `maxWidth`, then wraps; and as
/// tall as it needs up to `maxHeight`, past which it keeps its last lines
/// in view and lets the first ones go off the top (clipped, with a fade).
private struct VoiceTranscriptClamp<Content: View>: View {
    let maxWidth: CGFloat
    let maxHeight: CGFloat
    @ViewBuilder var content: () -> Content

    @State private var overflows = false

    var body: some View {
        let limit = maxHeight
        BottomClampLayout(maxWidth: maxWidth, maxHeight: maxHeight) {
            content()
                .onGeometryChange(for: Bool.self) { [limit] proxy in
                    proxy.size.height > limit + 0.5
                } action: { overflows = $0 }
        }
        .clipped()
        .mask {
            LinearGradient(
                stops: [
                    .init(color: overflows ? .clear : .black, location: 0),
                    .init(color: .black, location: overflows ? 0.28 : 0),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}

/// Offers its child at most `maxWidth` and no height limit, then reports
/// the child's size capped at `maxHeight` and pins the child's bottom to
/// its own — the overflow hangs off the top.
private struct BottomClampLayout: Layout {
    let maxWidth: CGFloat
    let maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let width = min(proposal.width ?? maxWidth, maxWidth)
        let size = child.sizeThatFits(ProposedViewSize(width: width, height: nil))
        return CGSize(width: min(size.width, width), height: min(size.height, maxHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let child = subviews.first else { return }
        let size = child.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
        child.place(
            at: CGPoint(x: bounds.minX, y: bounds.maxY),
            anchor: .bottomLeading,
            proposal: ProposedViewSize(width: bounds.width, height: size.height)
        )
    }
}

/// A small arc turning in the accent while a step runs; a blinking dot
/// under Reduce Motion.
private struct VoiceActivityIndicator: View {
    @State private var spinning = false

    var body: some View {
        if Theme.reduceMotion {
            BlinkingDot(color: Theme.accent, size: 6)
        } else {
            Circle()
                .trim(from: 0.12, to: 0.8)
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                .frame(width: 12, height: 12)
                .rotationEffect(.degrees(spinning ? 360 : 0))
                .animation(.linear(duration: 0.9).repeatForever(autoreverses: false), value: spinning)
                .onAppear { spinning = true }
        }
    }
}
