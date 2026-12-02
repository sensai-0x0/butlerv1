// Generated from shared/design/tokens.json by shared/design/generate.ts. Do not edit.
import AppKit
import SwiftUI

public enum ButlerTheme {
    public static let surface = Color(nsColor: adaptive(
        light: NSColor(srgbRed: 0.9686, green: 0.9725, blue: 0.9686, alpha: 1),
        dark: NSColor(srgbRed: 0.0902, green: 0.1255, blue: 0.1059, alpha: 1)
    ))
    public static let raised = Color(nsColor: adaptive(
        light: NSColor(srgbRed: 1.0000, green: 1.0000, blue: 1.0000, alpha: 1),
        dark: NSColor(srgbRed: 0.1294, green: 0.1725, blue: 0.1490, alpha: 1)
    ))
    public static let ink = Color(nsColor: adaptive(
        light: NSColor(srgbRed: 0.1843, green: 0.2667, blue: 0.2157, alpha: 1),
        dark: NSColor(srgbRed: 0.9059, green: 0.9255, blue: 0.9098, alpha: 1)
    ))
    public static let muted = Color(nsColor: adaptive(
        light: NSColor(srgbRed: 0.3647, green: 0.4157, blue: 0.3843, alpha: 1),
        dark: NSColor(srgbRed: 0.6039, green: 0.6549, blue: 0.6235, alpha: 1)
    ))
    public static let line = Color(nsColor: adaptive(
        light: NSColor(srgbRed: 0.8588, green: 0.8824, blue: 0.8627, alpha: 1),
        dark: NSColor(srgbRed: 0.1843, green: 0.2314, blue: 0.2039, alpha: 1)
    ))
    public static let listen = Color(nsColor: adaptive(
        light: NSColor(srgbRed: 0.2902, green: 0.4000, blue: 0.3373, alpha: 1),
        dark: NSColor(srgbRed: 0.5608, green: 0.6902, blue: 0.6078, alpha: 1)
    ))
    public static let record = Color(nsColor: adaptive(
        light: NSColor(srgbRed: 0.7098, green: 0.2549, blue: 0.1843, alpha: 1),
        dark: NSColor(srgbRed: 0.8863, green: 0.4392, blue: 0.3569, alpha: 1)
    ))
    public static let onAccent = Color(nsColor: adaptive(
        light: NSColor(srgbRed: 1.0000, green: 1.0000, blue: 1.0000, alpha: 1),
        dark: NSColor(srgbRed: 0.0902, green: 0.1255, blue: 0.1059, alpha: 1)
    ))
    public static let plate = Color(nsColor: adaptive(
        light: NSColor.clear,
        dark: NSColor(srgbRed: 0.9686, green: 0.9725, blue: 0.9686, alpha: 1)
    ))

    public enum Radius {
        public static let sm: CGFloat = 6
        public static let md: CGFloat = 10
        public static let lg: CGFloat = 14
    }

    public enum Space {
        public static let xs: CGFloat = 4
        public static let sm: CGFloat = 8
        public static let md: CGFloat = 12
        public static let lg: CGFloat = 16
    }

    public enum TextSize {
        public static let title: CGFloat = 15
        public static let body: CGFloat = 13
        public static let caption: CGFloat = 11.5
        public static let key: CGFloat = 10.5
    }

    public enum Panel {
        public static let chromeWidth: CGFloat = 320
        public static let macWidth: CGFloat = 380
        public static let macHeight: CGFloat = 460
    }

    public static let springStiffness: Double = 480
    public static let springDamping: Double = 34

    private static func adaptive(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .vibrantDark]) == nil ? light : dark
        }
    }
}
