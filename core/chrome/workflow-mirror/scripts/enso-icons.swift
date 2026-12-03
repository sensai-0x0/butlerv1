// Draws the toolbar icon: the enso at rest, as on Butler for Mac (docs/uiux-recommendations.md,
// principle 1). An open ring at 74% in enso green, which reads on light and dark toolbars.
// Run from core/chrome/workflow-mirror: `swift scripts/enso-icons.swift public/icon`.
import AppKit

let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "public/icon"
// Between the light (#4A6656) and dark (#8FB09B) enso tokens, so it holds contrast on both toolbars.
let enso = NSColor(srgbRed: 0.42, green: 0.56, blue: 0.48, alpha: 1)

for size in [16, 32, 48, 128] {
    let pixels = CGFloat(size)
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                                     samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0) else { fatalError("no bitmap") }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    // Same geometry as the 24-point mark: radius 8.5 of 24, stroke 2.3, starting at -110°.
    let scale = pixels / 24
    let lineWidth = max(1.6, 2.3 * scale)
    let path = NSBezierPath()
    path.appendArc(withCenter: NSPoint(x: pixels / 2, y: pixels / 2), radius: 8.5 * scale,
                   startAngle: 110, endAngle: 110 - 360 * 0.74, clockwise: true)
    path.lineWidth = lineWidth
    path.lineCapStyle = .round
    enso.setStroke()
    path.stroke()
    NSGraphicsContext.restoreGraphicsState()
    guard let png = rep.representation(using: .png, properties: [:]) else { fatalError("no png") }
    try png.write(to: URL(fileURLWithPath: "\(output)/\(size).png"))
    print("wrote \(output)/\(size).png")
}
