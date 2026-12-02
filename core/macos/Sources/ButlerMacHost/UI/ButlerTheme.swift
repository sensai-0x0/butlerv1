import AppKit
import SwiftUI

/// SwiftUI names for the Workflow Mirror panel, mapped onto the generated `DesignTokens`
/// (shared/design/tokens.json → build_tokens.py). No values live here; only names do.
public enum ButlerTheme {
    public static let surface = Color(nsColor: DesignTokens.Palette.surface)
    public static let raised = Color(nsColor: DesignTokens.Palette.raised)
    public static let ink = Color(nsColor: DesignTokens.Palette.textPrimary)
    public static let muted = Color(nsColor: DesignTokens.Palette.textSecondary)
    public static let line = Color(nsColor: DesignTokens.Palette.line)
    /// Enso green: Butler is following along.
    public static let listen = Color(nsColor: DesignTokens.Palette.accent)
    /// Seal red: Butler is building a workflow.
    public static let record = Color(nsColor: DesignTokens.Palette.record)
    public static let onAccent = Color(nsColor: DesignTokens.Palette.onAccent)
    /// Behind the logo: none in light mode; a paper disc in dark mode so the green enso stays legible.
    public static let plate = Color(nsColor: NSColor(name: "butler.plate") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? DesignTokens.Palette.textPrimary : .clear
    })

    public enum Radius {
        public static let sm = DesignTokens.Radius.sm
        public static let md = DesignTokens.Radius.md
        public static let lg = DesignTokens.Radius.lg
    }

    public enum Space {
        public static let xs = DesignTokens.Spacing.s1
        public static let sm = DesignTokens.Spacing.s2
        public static let md = DesignTokens.Spacing.s3
        public static let lg = DesignTokens.Spacing.s4
    }

    public enum TextSize {
        public static let title = DesignTokens.TypeSize.title
        public static let body = DesignTokens.TypeSize.body
        public static let caption = DesignTokens.TypeSize.caption
        public static let key = DesignTokens.TypeSize.key
    }

    public enum Panel {
        public static let macWidth = DesignTokens.Size.mirrorWidth
        public static let macHeight = DesignTokens.Size.mirrorHeight
    }
}
