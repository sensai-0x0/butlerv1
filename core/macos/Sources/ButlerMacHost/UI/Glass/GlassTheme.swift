import AppKit
import SwiftUI

/// Glass & Enso, in SwiftUI. Colour comes from the generated tokens; the tints and hairlines are
/// derived from them so light and dark stay in step. Motion answers the person: `move` for views,
/// width and sheets, `pop` for presses and toggles, and a short crossfade under Reduce Motion.
enum Glass {
    static let ink = ButlerStyle.textPrimary
    static let ink2 = ButlerStyle.textSecondary
    static let enso = ButlerStyle.accent
    static let record = ButlerStyle.record
    static let amber = ButlerStyle.warning
    static let danger = ButlerStyle.danger
    static let onEnso = ButlerStyle.onAccent

    static let ensoTint = enso.opacity(0.14)
    static let recordTint = record.opacity(0.09)
    static let hover = ink.opacity(0.06)
    static let line = ink.opacity(0.10)
    static let idle = ink.opacity(0.42)

    static let radius: CGFloat = 13
    static let rowRadius: CGFloat = 8
    static let buttonRadius: CGFloat = 7

    // Type, SF Pro only: 16 read-backs, 14 offers, 13 rows, 12 body, 11 status, 10 counts.
    static let readback = Font.system(size: 16, weight: .medium)
    static let offer = Font.system(size: 14, weight: .semibold)
    static let rowTitle = Font.system(size: 13)
    static let rowStrong = Font.system(size: 13, weight: .medium)
    static let heading = Font.system(size: 13, weight: .semibold)
    static let body = Font.system(size: 12)
    static let button = Font.system(size: 12, weight: .medium)
    static let status = Font.system(size: 11)
    static let count = Font.system(size: 11).monospacedDigit()
    static let micro = Font.system(size: 10).monospacedDigit()

    static func move(_ reduce: Bool) -> Animation {
        reduce ? .easeInOut(duration: 0.12)
            : .spring(response: DesignTokens.Motion.springResponse, dampingFraction: DesignTokens.Motion.springDamping)
    }

    static func pop(_ reduce: Bool) -> Animation {
        reduce ? .easeInOut(duration: 0.12)
            : .spring(response: DesignTokens.Motion.popResponse, dampingFraction: DesignTokens.Motion.popDamping)
    }
}

/// The pane of glass: the popover material with a light rim, or a solid surface under
/// Reduce Transparency, so text never sits on a busy background.
struct GlassPane: View {
    var cornerRadius: CGFloat = Glass.radius
    /// Sheets sit over other text, so they are nearly opaque to keep their message readable.
    var solid = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.glassSnapshot) private var snapshot

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            if reduceTransparency {
                shape.fill(ButlerStyle.surface)
            } else if solid {
                shape.fill(ButlerStyle.surface)
            } else if snapshot {
                // Offscreen renders can't sample the desktop; this matches the design's 72% fallback.
                shape.fill(ButlerStyle.surface.opacity(scheme == .dark ? 0.82 : 0.78))
            } else {
                GlassMaterial().clipShape(shape)
                shape.fill(ButlerStyle.surface.opacity(scheme == .dark ? 0.35 : 0.45))
            }
        }
        .overlay(shape.strokeBorder(Color.white.opacity(scheme == .dark ? 0.12 : 0.6), lineWidth: 0.5))
        .overlay(shape.stroke(Color.black.opacity(scheme == .dark ? 0.5 : 0.16), lineWidth: 0.5))
    }
}

private struct GlassMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

private struct GlassSnapshotKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True only in design-review snapshots, where the desktop behind the glass is a painted backdrop.
    var glassSnapshot: Bool {
        get { self[GlassSnapshotKey.self] }
        set { self[GlassSnapshotKey.self] = newValue }
    }
}

/// A hover highlight that follows the pointer, as on native menus.
struct GlassHover: ViewModifier {
    var selected = false
    var radius: CGFloat = Glass.rowRadius
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(selected ? Glass.ensoTint : (hovering ? Glass.hover : .clear))
            )
            .onHover { hovering = $0 }
    }
}

extension View {
    func glassHover(selected: Bool = false, radius: CGFloat = Glass.rowRadius) -> some View {
        modifier(GlassHover(selected: selected, radius: radius))
    }
}
