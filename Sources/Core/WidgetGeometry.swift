import AppKit

/// Screen edge the widget strip is docked to.
enum WidgetEdge: String {
    case left
    case right
    case top
    case bottom

    /// Left/right edges lay the icon strip out vertically.
    var isVertical: Bool { self == .left || self == .right }
}

enum WidgetMetrics {
    /// Icon cell side (circular, visionOS ornament) — compact.
    static let cell: CGFloat = 36
    static let spacing: CGFloat = 6
    /// Strip thickness across its axis.
    static let thickness: CGFloat = 44
    /// Gap between the strip and the screen edge.
    static let edgeInset: CGFloat = 6
    /// Gap between the strip and the opened panel.
    static let panelGap: CGFloat = 8
    /// Strip corner radius — squarish, matches the panel language.
    static let radius: CGFloat = 14
    /// Drag-handle dots zone at the strip's leading end.
    static let gripSize: CGFloat = 14
    static let endPadding: CGFloat = 6
    /// Widget panel: user-resizable in both axes — width grip on the outer
    /// edge, height grip on the bottom. Defaults are deliberately compact.
    static let panelMinWidth: CGFloat = 300
    static let panelMaxWidth: CGFloat = 900
    static let panelMinHeight: CGFloat = 260
    static let panelMaxHeight: CGFloat = 1200
    static let panelDefaultSize = CGSize(width: 340, height: 360)
    /// The Settings module's panel: sized on its own, so a roomy Settings
    /// does not make every module large. Same limits as the module panel.
    static let settingsPanelDefaultSize = CGSize(width: 720, height: 520)
    /// Delay before shrinking the window after the close animation (ms).
    static let windowCollapseDelayMilliseconds = 450
}

/// Pure frame math for the edge-docked widget. All rects are in Cocoa screen
/// coordinates (y-up) unless named "local" — those are window-local SwiftUI
/// coordinates (y-down, origin at the window's top-left). `visibleFrame` is
/// that of the display the strip is on (see StripDisplay).
enum WidgetGeometry {
    struct ExpandedLayout {
        let window: NSRect
        let stripLocal: CGRect
        let panelLocal: CGRect
    }

    /// Minimized (⌃⌥H): the strip rolls up to its grip plus the first
    /// module button — same shape and thickness, just shorter.
    static func stripLength(iconCount: Int, minimized: Bool = false) -> CGFloat {
        let shown = minimized ? min(iconCount, 1) : iconCount
        let icons = CGFloat(shown) * WidgetMetrics.cell
            + CGFloat(max(0, shown - 1)) * WidgetMetrics.spacing
        return WidgetMetrics.endPadding * 2 + WidgetMetrics.gripSize
            + WidgetMetrics.spacing + icons
    }

    static func stripSize(iconCount: Int, edge: WidgetEdge, minimized: Bool = false) -> CGSize {
        let length = stripLength(iconCount: iconCount, minimized: minimized)
        return edge.isVertical
            ? CGSize(width: WidgetMetrics.thickness, height: length)
            : CGSize(width: length, height: WidgetMetrics.thickness)
    }

    /// Strip rect on screen; `offset` is the normalized 0…1 position of the
    /// strip's center along the edge (survives resolution changes).
    ///
    /// Minimizing keeps the leading edge — the top for a side dock — pinned,
    /// so the widget rolls up into itself instead of sliding along the edge.
    static func stripFrame(
        edge: WidgetEdge,
        offset: Double,
        iconCount: Int,
        minimized: Bool = false,
        in visibleFrame: CGRect
    ) -> NSRect {
        let full = fullStripFrame(edge: edge, offset: offset, iconCount: iconCount, in: visibleFrame)
        guard minimized else { return full }
        let size = stripSize(iconCount: iconCount, edge: edge, minimized: true)
        return edge.isVertical
            ? NSRect(x: full.minX, y: full.maxY - size.height, width: size.width, height: size.height)
            : NSRect(x: full.minX, y: full.minY, width: size.width, height: size.height)
    }

    private static func fullStripFrame(
        edge: WidgetEdge,
        offset: Double,
        iconCount: Int,
        in vf: CGRect
    ) -> NSRect {
        let center = CGPoint(x: vf.minX + offset * vf.width, y: vf.minY + offset * vf.height)
        var frame = centered(on: center, size: stripSize(iconCount: iconCount, edge: edge), in: vf)
        let inset = WidgetMetrics.edgeInset
        switch edge {
        case .left: frame.origin.x = vf.minX + inset
        case .right: frame.origin.x = vf.maxX - inset - frame.width
        case .bottom: frame.origin.y = vf.minY + inset
        case .top: frame.origin.y = vf.maxY - inset - frame.height
        }
        return frame
    }

    /// `size` beside the strip, on the side facing the screen centre: centred
    /// on the strip along its axis and held inside the visible frame there.
    private static func frame(beside strip: NSRect, edge: WidgetEdge, size: CGSize, in vf: CGRect) -> NSRect {
        var frame = centered(on: CGPoint(x: strip.midX, y: strip.midY), size: size, in: vf)
        let gap = WidgetMetrics.panelGap
        switch edge {
        case .left: frame.origin.x = strip.maxX + gap
        case .right: frame.origin.x = strip.minX - gap - size.width
        case .bottom: frame.origin.y = strip.maxY + gap
        case .top: frame.origin.y = strip.minY - gap - size.height
        }
        return frame
    }

    /// Window rect covering strip + panel, plus both rects in window-local
    /// SwiftUI coordinates. The panel opens inward from the edge, centered on
    /// the strip and clamped to the visible frame — the strip never moves.
    static func expandedLayout(
        edge: WidgetEdge,
        offset: Double,
        iconCount: Int,
        panelSize: CGSize,
        in visibleFrame: CGRect
    ) -> ExpandedLayout {
        let vf = visibleFrame
        let strip = stripFrame(edge: edge, offset: offset, iconCount: iconCount, in: visibleFrame)
        let gap = WidgetMetrics.panelGap
        let inset = WidgetMetrics.edgeInset

        // Room left for the panel between the strip and the far screen edge.
        let available: CGSize = switch edge {
        case .left: CGSize(width: vf.maxX - strip.maxX - gap - inset, height: vf.height)
        case .right: CGSize(width: strip.minX - gap - vf.minX - inset, height: vf.height)
        case .bottom: CGSize(width: vf.width, height: vf.maxY - strip.maxY - gap - inset)
        case .top: CGSize(width: vf.width, height: strip.minY - gap - vf.minY - inset)
        }
        // Both axes are user-sized, clamped to what the screen leaves. On a
        // side dock the panel stays centered on the strip, so height growth
        // spreads both ways until a screen edge pushes back.
        let size = CGSize(
            width: min(panelSize.width, available.width),
            height: min(panelSize.height, available.height)
        )

        let panel = frame(beside: strip, edge: edge, size: size, in: vf)
        let window = strip.union(panel)
        return ExpandedLayout(
            window: window,
            stripLocal: localRect(strip, in: window),
            panelLocal: localRect(panel, in: window)
        )
    }

    /// Live event pill beside the strip, on the side facing the screen
    /// centre (the same side a panel opens on), centred on the strip along
    /// its axis and clamped to the visible frame. The strip never moves.
    static func eventPillFrame(strip: NSRect, edge: WidgetEdge, pillSize size: CGSize, visibleFrame vf: NSRect) -> NSRect {
        let pill = frame(beside: strip, edge: edge, size: size, in: vf)
        return centered(on: CGPoint(x: pill.midX, y: pill.midY), size: size, in: vf)
    }

    /// Nearest edge + normalized offset for a dropped strip frame.
    static func nearestPlacement(for frame: NSRect, in visibleFrame: CGRect) -> (edge: WidgetEdge, offset: Double) {
        let vf = visibleFrame
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let distances: [(WidgetEdge, CGFloat)] = [
            (.left, center.x - vf.minX),
            (.right, vf.maxX - center.x),
            (.bottom, center.y - vf.minY),
            (.top, vf.maxY - center.y),
        ]
        let edge = distances.min { $0.1 < $1.1 }!.0
        let offset: Double = edge.isVertical
            ? (center.y - vf.minY) / max(vf.height, 1)
            : (center.x - vf.minX) / max(vf.width, 1)
        return (edge, min(max(offset, 0), 1))
    }

    // MARK: - Panel size limits

    /// Panel width within the fixed limits and what the strip's display
    /// leaves; `screenFrame` is nil when no display is known.
    static func clampedPanelWidth(_ width: CGFloat, screenFrame: CGRect?) -> CGFloat {
        var maxWidth = WidgetMetrics.panelMaxWidth
        if let screenFrame {
            maxWidth = min(maxWidth, screenFrame.width - 80)
        }
        return min(max(width, WidgetMetrics.panelMinWidth), maxWidth)
    }

    /// The width a module panel opens at: the saved one, raised to what the
    /// module on screen needs at least (a messenger's web client breaks below
    /// ~700pt), then held to the same limits as any saved width. Pure on
    /// purpose — the saved width itself is never touched, so leaving the
    /// module brings the user's width back.
    static func panelWidth(saved: CGFloat, minimum: CGFloat?, screenFrame: CGRect?) -> CGFloat {
        clampedPanelWidth(max(saved, minimum ?? 0), screenFrame: screenFrame)
    }

    /// What a drag of the width grip writes to the saved width. `start` is
    /// the width on screen when the drag began. Under a minimum, a drag
    /// that would go narrower than it changes nothing: the panel cannot
    /// follow, and the user's saved width must not be overwritten for
    /// nothing. Nil = leave the saved width alone.
    static func draggedPanelWidth(start: CGFloat, delta: CGFloat, minimum: CGFloat?) -> CGFloat? {
        let width = start + delta
        guard let minimum else { return width }
        return width >= minimum ? width : nil
    }

    /// Panel height, same rule against the display's visible frame.
    static func clampedPanelHeight(_ height: CGFloat, visibleFrame: CGRect?) -> CGFloat {
        var maxHeight = WidgetMetrics.panelMaxHeight
        if let visibleFrame {
            maxHeight = min(maxHeight, visibleFrame.height - 2 * WidgetMetrics.edgeInset)
        }
        return min(max(height, WidgetMetrics.panelMinHeight), maxHeight)
    }

    /// Both axes at once (the Settings panel size).
    static func clampedPanelSize(_ size: CGSize, screenFrame: CGRect?, visibleFrame: CGRect?) -> CGSize {
        CGSize(
            width: clampedPanelWidth(size.width, screenFrame: screenFrame),
            height: clampedPanelHeight(size.height, visibleFrame: visibleFrame)
        )
    }

    /// Cocoa screen rect → window-local SwiftUI rect (y flipped).
    private static func localRect(_ rect: NSRect, in window: NSRect) -> CGRect {
        CGRect(
            x: rect.minX - window.minX,
            y: window.maxY - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    /// `size` centred on a point and held inside `vf`; a size larger than it
    /// starts at its lower left.
    private static func centered(on center: CGPoint, size: CGSize, in vf: CGRect) -> NSRect {
        NSRect(
            x: min(max(center.x - size.width / 2, vf.minX), max(vf.maxX - size.width, vf.minX)),
            y: min(max(center.y - size.height / 2, vf.minY), max(vf.maxY - size.height, vf.minY)),
            width: size.width,
            height: size.height
        )
    }
}
