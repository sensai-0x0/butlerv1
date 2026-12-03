import AppKit
import SwiftUI

/// Filled (primary) or hairline (secondary) capsule button that answers a press with the pop spring.
struct QuickBarButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary }

    let kind: Kind
    let theme: QuickBarTheme
    var selected = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: theme.metrics.controlRadius, style: .continuous)
        return configuration.label
            .font(.system(size: theme.metrics.bodySize - 1, weight: .medium))
            .padding(.horizontal, theme.metrics.inset - 4)
            .frame(height: theme.metrics.controlHeight)
            .foregroundStyle(kind == .primary ? theme.palette.onAccent : theme.palette.textPrimary)
            .background {
                if kind == .primary {
                    shape.fill(theme.palette.accent)
                } else {
                    shape.fill(selected ? theme.palette.line : .clear)
                    shape.strokeBorder(theme.palette.line, lineWidth: 1)
                }
            }
            .contentShape(shape)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(theme.motion(theme.pop, reduce: reduceMotion), value: configuration.isPressed)
    }
}

/// Square icon button for the input row (open app, run).
struct QuickBarIconButtonStyle: ButtonStyle {
    let theme: QuickBarTheme
    let filled: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: theme.metrics.controlRadius, style: .continuous)
        return configuration.label
            .font(.system(size: theme.metrics.bodySize, weight: .semibold))
            .frame(width: theme.metrics.controlHeight, height: theme.metrics.controlHeight)
            .foregroundStyle(filled ? theme.palette.onAccent : theme.palette.textSecondary)
            .background(shape.fill(filled ? theme.palette.accent : theme.palette.line.opacity(isEnabled ? 1 : 0.6)))
            .contentShape(shape)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
            .animation(theme.motion(theme.pop, reduce: reduceMotion), value: configuration.isPressed)
            .animation(theme.motion(theme.move, reduce: reduceMotion), value: filled)
    }
}

/// Behind-window glass. Falls back to the system's opaque material when Reduce Transparency is on.
struct QuickBarGlass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
