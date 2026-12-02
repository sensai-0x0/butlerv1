import AppKit
import SwiftUI

/// SwiftUI access to the generated design tokens plus the system accessibility settings
/// that change how Butler draws (task-uiux 7.2).
enum ButlerStyle {
    static let accent = Color(nsColor: DesignTokens.Palette.accent)
    static let record = Color(nsColor: DesignTokens.Palette.record)
    static let surface = Color(nsColor: DesignTokens.Palette.surface)
    static let raised = Color(nsColor: DesignTokens.Palette.raised)
    static let textPrimary = Color(nsColor: DesignTokens.Palette.textPrimary)
    static let textSecondary = Color(nsColor: DesignTokens.Palette.textSecondary)
    static let line = Color(nsColor: DesignTokens.Palette.line)
    static let success = Color(nsColor: DesignTokens.Palette.success)
    static let warning = Color(nsColor: DesignTokens.Palette.warning)
    static let danger = Color(nsColor: DesignTokens.Palette.danger)
    static let onAccent = Color(nsColor: DesignTokens.Palette.onAccent)

    static let display = Font.system(size: DesignTokens.TypeSize.display, weight: .semibold)
    static let heading = Font.system(size: DesignTokens.TypeSize.heading, weight: .semibold)
    static let title = Font.system(size: DesignTokens.TypeSize.title, weight: .semibold)
    static let body = Font.system(size: DesignTokens.TypeSize.body)
    static let label = Font.system(size: DesignTokens.TypeSize.label, weight: .medium)
    static let caption = Font.system(size: DesignTokens.TypeSize.caption)
    static let mono = Font.system(size: DesignTokens.TypeSize.mono, design: .monospaced)

    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var reduceTransparency: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
    static var increaseContrast: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }

    /// Duration-token animation, or none when Reduce Motion is on.
    static func animation(_ duration: TimeInterval) -> Animation? {
        reduceMotion ? nil : .easeOut(duration: duration)
    }
}

/// Popover material, or a solid surface when Reduce Transparency is on.
struct ButlerSurface: View {
    var cornerRadius: CGFloat

    var body: some View {
        Group {
            if ButlerStyle.reduceTransparency {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(ButlerStyle.surface)
            } else {
                VisualEffectBackground(cornerRadius: cornerRadius)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(ButlerStyle.line, lineWidth: ButlerStyle.increaseContrast ? 1.5 : 1)
        )
    }
}

private struct VisualEffectBackground: NSViewRepresentable {
    var cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.layer?.cornerRadius = cornerRadius
    }
}

/// The open enso glyph from the logo, used on chips.
struct EnsoGlyph: View {
    var color: Color = ButlerStyle.accent
    var size: CGFloat = 12

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.84)
            .stroke(color, style: StrokeStyle(lineWidth: size / 6, lineCap: .round))
            .rotationEffect(.degrees(115))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
