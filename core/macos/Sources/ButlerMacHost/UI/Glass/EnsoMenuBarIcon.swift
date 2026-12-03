import AppKit

/// The enso in the menu bar, drawn to match the panel's mark: an open ring while listening,
/// a closed ring with a dot when Butler has an offer, and a wide gap when paused.
/// Quiet states are templates so macOS tints them with the menu bar; an offer is enso green.
@MainActor
enum EnsoMenuBarIcon {
    static func image(for presence: EnsoPresence) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let offering = presence == .offering
        let image = NSImage(size: size, flipped: false) { rect in
            let color = offering ? DesignTokens.Palette.accent : NSColor.black
            color.setStroke()
            color.setFill()
            let radius: CGFloat = 6.6
            let center = NSPoint(x: rect.midX, y: rect.midY)
            let ring = NSBezierPath()
            // Start where the panel's ring starts (-110° from 3 o'clock, clockwise on screen).
            let start: CGFloat = 110
            let sweep = 360 * presence.arc
            ring.appendArc(withCenter: center, radius: radius, startAngle: start, endAngle: start - sweep, clockwise: true)
            ring.lineWidth = 1.9
            ring.lineCapStyle = .round
            ring.stroke()
            if offering || presence == .recording {
                NSBezierPath(ovalIn: NSRect(x: center.x - 2, y: center.y - 2, width: 4, height: 4)).fill()
            }
            return true
        }
        image.isTemplate = !offering
        image.accessibilityDescription = "Butler"
        return image
    }
}
