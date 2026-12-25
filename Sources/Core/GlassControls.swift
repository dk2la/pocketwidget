import SwiftUI

/// Widget material appearance; `.auto` follows the system appearance.
enum GlassAppearance: String {
    case light
    case dark
    case auto

    func resolvedDark(for colorScheme: ColorScheme) -> Bool {
        switch self {
        case .light: false
        case .dark: true
        case .auto: colorScheme == .dark
        }
    }
}

/// visionOS-style glass: system blur behind the window plus an appearance
/// tint and a 1px inner stroke. One recipe for every V3 surface.
struct GlassSurface<S: Shape>: View {
    let shape: S
    var dark = true

    var body: some View {
        shape.fill(.ultraThinMaterial)
            .overlay(shape.fill(dark ? Theme.glassTintDark : Theme.glassTintLight))
            .overlay(shape.stroke(dark ? Theme.glassStrokeDark : Theme.glassStrokeLight, lineWidth: 1))
    }
}

extension View {
    /// Every click on `shape` stays in Pocket, gaps and padding included;
    /// outside it (rounded corners, shadow) clicks still pass through.
    func solidHitArea(_ shape: some Shape) -> some View {
        background(shape.fill(Color.black.opacity(PanelHitArea.backingOpacity)))
    }
}

/// Square-ish glass icon button: ghost (raised glass) or solid (acid accent
/// with a dark glyph).
struct CircleGlassButton: View {
    let systemName: String
    var size: CGFloat = 32
    var solid = false
    let action: () -> Void

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size * 0.38, weight: .medium))
                .foregroundStyle(solid ? Theme.inkOnAccent : Theme.textPrimary)
                .frame(width: size, height: size)
                .background(shape.fill(solid ? Theme.accent : Theme.raisedFill))
                .contentShape(shape)
        }
        .buttonStyle(PressableStyle())
    }
}

/// Text button on raised glass: primary is solid acid green with dark label.
struct GlassCapsuleButton: View {
    let label: String
    var systemName: String?
    var isPrimary = false
    var enabled = true
    var tint: Color?
    let action: () -> Void

    var body: some View {
        ModuleButton(
            label: label,
            systemName: systemName,
            kind: isPrimary ? .accent : .ghost,
            isCapsule: true,
            enabled: enabled,
            tint: isPrimary ? nil : tint,
            action: action
        )
    }
}

/// Small ✕ on a list row (notes, shelf).
struct RowRemoveButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Theme.textTertiary)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.raisedFill))
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(PressableStyle())
    }
}

extension View {
    /// The mail-row frame every module list shares: 12/8 padding on card
    /// fill; `raised` lifts the highlighted row. `floating` puts an opaque
    /// sheet under the fill, for a row laid over other content (a toast),
    /// so it keeps the same shape and size as the rows it covers.
    func cardRow(raised: Bool = false, floating: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
        return padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(raised ? Theme.raisedFill.opacity(0.7) : Theme.cardFill, in: shape)
            .background(floating ? Theme.sheetFill : .clear, in: shape)
            .contentShape(shape)
    }
}

/// Interactive continuous track: drag or click anywhere to jump. The knob
/// follows the pointer live; `onSeek` fires once with the target fraction
/// on release.
struct ScrubberBar: View {
    let fraction: Double
    var fillColor: Color = Theme.accent
    let onSeek: (Double) -> Void

    @State private var dragFraction: Double?

    var body: some View {
        GeometryReader { proxy in
            let fraction = { (x: CGFloat) in max(0, min(1, x / max(proxy.size.width, 1))) }
            let shown = dragFraction ?? max(0, min(1, self.fraction))
            let x = proxy.size.width * shown
            ZStack(alignment: .leading) {
                GlassProgressBar(fraction: shown, fillColor: fillColor)
                Circle().fill(Color.white)
                    .frame(width: 11, height: 11)
                    // The knob grows while held — "picked up", like a real
                    // fader cap under a finger.
                    .scaleEffect(dragFraction != nil ? 1.25 : 1)
                    .offset(x: min(max(0, x - 5.5), max(0, proxy.size.width - 11)))
                    .animation(.easeOut(duration: 0.15), value: dragFraction != nil)
            }
            .frame(maxHeight: .infinity, alignment: .center)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { dragFraction = fraction($0.location.x) }
                    .onEnded {
                        dragFraction = nil
                        onSeek(fraction($0.location.x))
                    }
            )
        }
        .frame(height: 14)
    }
}

/// Thin continuous progress track (V3): 4px, white 18% track, white fill.
/// Values jump — no animation by design.
struct GlassProgressBar: View {
    let fraction: Double
    var fillColor: Color = Color.white.opacity(0.9)

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.18))
                Capsule().fill(fillColor)
                    .frame(width: max(4, proxy.size.width * max(0, min(1, fraction))))
            }
        }
        .frame(height: 4)
    }
}
