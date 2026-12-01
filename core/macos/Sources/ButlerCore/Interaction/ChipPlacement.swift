import CoreGraphics
import Foundation

/// Positions a chip or card next to content without covering it (task-uiux 3.2 / 3.3).
/// Coordinates are bottom-left origin screen space, as AppKit uses.
public enum ChipPlacement {
    public static let gap: CGFloat = 8

    /// Places `size` above the anchor's trailing edge, flipping below when there is no room,
    /// then clamps horizontally to `visible`. The result never intersects `anchor`
    /// unless the anchor fills the whole visible frame.
    public static func frame(for size: CGSize, anchor: CGRect, visible: CGRect) -> CGRect {
        let preferredX = anchor.maxX - size.width
        let x = min(max(preferredX, visible.minX + gap), visible.maxX - size.width - gap)

        let above = CGRect(x: x, y: anchor.maxY + gap, width: size.width, height: size.height)
        if above.maxY <= visible.maxY - gap { return above }

        let below = CGRect(x: x, y: anchor.minY - gap - size.height, width: size.width, height: size.height)
        if below.minY >= visible.minY + gap { return below }

        // No vertical room: sit beside the anchor, on whichever side has more space.
        let rightSpace = visible.maxX - anchor.maxX
        let leftSpace = anchor.minX - visible.minX
        let sideX = rightSpace >= leftSpace ? anchor.maxX + gap : anchor.minX - gap - size.width
        let y = min(max(anchor.midY - size.height / 2, visible.minY + gap), visible.maxY - size.height - gap)
        return CGRect(x: sideX, y: y, width: size.width, height: size.height)
    }

    /// Converts an Accessibility rect (top-left origin, primary screen height `primaryHeight`)
    /// into AppKit's bottom-left origin coordinates.
    public static func fromAccessibility(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}
