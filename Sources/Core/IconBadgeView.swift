import SwiftUI

/// Draws an `IconBadge` inside a strip cell, below the glyph. The cell is
/// small, so both badges hug its bottom edge and the glyph moves up to make
/// room (see `IconBadgeView.glyphLift`).
struct IconBadgeView: View {
    let badge: IconBadge

    /// How far the glyph rises while a badge sits under it.
    static let glyphLift: CGFloat = 5

    var body: some View {
        switch badge {
        case .timer(let remaining):
            Text(TimeFormat.mmss(remaining))
                .font(Theme.mono(8, .semibold))
                .monospacedDigit()
                .foregroundStyle(Theme.accent)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 3)
                .padding(.vertical, 1)
                .background(Capsule().fill(Theme.accentWash))
                .padding(.bottom, 2)
                .accessibilityIdentifier("strip.badge.timer")
                .accessibilityLabel(L10n.t(.modTimer) + " " + TimeFormat.mmss(remaining))
        case .musicPlaying:
            LiveBars()
                .padding(.bottom, 5)
                .accessibilityElement()
                .accessibilityIdentifier("strip.badge.music")
                .accessibilityLabel(L10n.t(.modMusic))
        }
    }
}

/// Three tiny equalizer bars that bob while music plays. Reduce Motion
/// keeps them still at staggered heights.
private struct LiveBars: View {
    private static let samples = 24
    private static let period = 2 * Double.pi / 7
    private static let waves: [[CGFloat]] = [0, 1.9, 3.7].map { phase in
        (0..<samples).map { 4 + 2 * sin(2 * .pi * Double($0) / Double(samples) + phase) }
    }

    var body: some View {
        WaveBars(
            heights: Theme.reduceMotion ? [[3.5], [6], [4.5]] : Self.waves,
            step: Self.period / Double(Self.samples),
            color: Theme.accent,
            spacing: 1.5
        )
        .frame(height: 6)
    }
}
