import CoreGraphics

/// Where the voice capsule's window goes: below-right of the cursor, like a
/// tooltip, flipped to the left or above where the screen runs out, and
/// clamped into the visible frame. The window is sized for the largest
/// capsule; the capsule grows inside it away from the cursor, so the
/// `grows…` flags tell the view which corner to pin it to.
enum VoiceCapsuleGeometry {
    /// From the cursor's hot spot to the capsule's near edge.
    static let cursorOffset = CGSize(width: 16, height: 18)

    struct Placement: Equatable {
        /// The window, in Cocoa screen coordinates.
        var frame: CGRect
        /// Capsule pinned to the window's left edge (else its right).
        var growsRight: Bool
        /// Capsule pinned to the window's top edge (else its bottom).
        var growsDown: Bool
    }

    /// `inset` is the transparent margin around the capsule inside the
    /// window (room for the shadow and the appear animation).
    static func placement(cursor: CGPoint, panelSize: CGSize, inset: CGFloat, visibleFrame: CGRect) -> Placement {
        let dx = cursorOffset.width - inset
        let dy = cursorOffset.height - inset
        var x = cursor.x + dx
        var growsRight = true
        if x + panelSize.width > visibleFrame.maxX {
            x = cursor.x - dx - panelSize.width
            growsRight = false
        }
        var y = cursor.y - dy - panelSize.height
        var growsDown = true
        if y < visibleFrame.minY {
            y = cursor.y + dy
            growsDown = false
        }
        x = min(max(x, visibleFrame.minX), visibleFrame.maxX - panelSize.width)
        x = max(x, visibleFrame.minX)
        y = min(max(y, visibleFrame.minY), visibleFrame.maxY - panelSize.height)
        y = max(y, visibleFrame.minY)
        return Placement(
            frame: CGRect(origin: CGPoint(x: x, y: y), size: panelSize),
            growsRight: growsRight,
            growsDown: growsDown
        )
    }
}
