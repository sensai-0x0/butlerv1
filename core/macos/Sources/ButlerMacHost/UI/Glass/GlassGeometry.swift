import CoreGraphics

/// Screen geometry for the glass panel, in AppKit screen coordinates (origin bottom-left).
/// The window is transparent and always a little larger than the glass, so the glass can spring
/// between two shapes inside it and its shadow is never clipped.
enum GlassGeometry {
    /// Space between the menu bar and the top of the glass.
    static let gap: CGFloat = 6
    /// Room around the glass for its shadow.
    static let shadowPad: CGFloat = 40

    /// Where the glass sits: right edge under the menu-bar mark, clamped to the screen; Focus is
    /// centred with the standard margin.
    static func glassRect(size: CGSize, anchorMaxX: CGFloat, visible: CGRect, focus: Bool) -> CGRect {
        let margin = GlassSizing.margin
        if focus {
            return CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                          width: size.width, height: size.height)
        }
        let maxX = min(max(anchorMaxX, visible.minX + margin + size.width), visible.maxX - margin)
        return CGRect(x: maxX - size.width, y: visible.maxY - gap - size.height, width: size.width, height: size.height)
    }

    /// The window frame that holds every given glass rect plus the shadow pad.
    static func windowFrame(covering rects: [CGRect]) -> CGRect {
        let union = rects.dropFirst().reduce(rects.first ?? .zero) { $0.union($1) }
        return union.insetBy(dx: -shadowPad, dy: -shadowPad)
    }

    /// A screen rect in the window's SwiftUI coordinates (origin top-left).
    static func local(_ rect: CGRect, in window: CGRect) -> CGRect {
        CGRect(x: rect.minX - window.minX, y: window.maxY - rect.maxY, width: rect.width, height: rect.height)
    }
}
