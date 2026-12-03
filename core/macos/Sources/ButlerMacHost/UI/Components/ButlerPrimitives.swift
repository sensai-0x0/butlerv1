import SwiftUI

/// Shared controls for the console and compact panel. Keep visual decisions here rather than
/// styling each screen independently; platform behavior remains native SwiftUI.
enum ButlerButtonVariant {
    case primary
    case secondary
    case ghost
    case destructive
}

struct ButlerButtonStyle: ButtonStyle {
    let variant: ButlerButtonVariant

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    /// Glass & Enso: 26 point buttons with a 7 point radius that press down with the pop spring.
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Glass.buttonRadius, style: .continuous)
        return configuration.label
            .font(ButlerStyle.label)
            .foregroundStyle(foreground)
            .padding(.horizontal, DesignTokens.Spacing.s3)
            .frame(minHeight: 26)
            .background(background(configuration.isPressed))
            .overlay(border)
            .clipShape(shape)
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(Glass.pop(reduceMotion), value: configuration.isPressed)
            .animation(reduceMotion ? nil : ButlerStyle.animation(DesignTokens.Motion.fast), value: isHovering)
            .onHover { isHovering = $0 }
    }

    private var foreground: Color {
        switch variant {
        case .primary: ButlerStyle.onAccent
        case .destructive: ButlerStyle.danger
        case .secondary, .ghost: ButlerStyle.textPrimary
        }
    }

    private func background(_ pressed: Bool) -> some View {
        let fill: Color
        switch variant {
        case .primary:
            fill = ButlerStyle.accent.opacity(pressed ? 0.78 : 1)
        case .secondary:
            fill = isHovering || pressed ? Glass.ink.opacity(0.09) : Glass.hover
        case .ghost:
            fill = isHovering || pressed ? Glass.hover : .clear
        case .destructive:
            fill = isHovering || pressed ? ButlerStyle.danger.opacity(0.1) : .clear
        }
        return RoundedRectangle(cornerRadius: Glass.buttonRadius, style: .continuous).fill(fill)
    }

    @ViewBuilder private var border: some View {
        switch variant {
        case .secondary where ButlerStyle.increaseContrast:
            RoundedRectangle(cornerRadius: Glass.buttonRadius, style: .continuous)
                .strokeBorder(ButlerStyle.line, lineWidth: 1.5)
        default:
            EmptyView()
        }
    }
}

extension View {
    func butlerButton(_ variant: ButlerButtonVariant = .secondary) -> some View {
        buttonStyle(ButlerButtonStyle(variant: variant))
    }
}

struct ButlerIconButton: View {
    let systemName: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(ButlerStyle.body)
                .frame(width: DesignTokens.Size.minTarget, height: DesignTokens.Size.minTarget)
        }
        .butlerButton(.ghost)
        .accessibilityLabel(label)
        .help(label)
    }
}

struct ButlerAsyncButton: View {
    let title: String
    var systemName: String? = nil
    var variant: ButlerButtonVariant = .secondary
    let action: () async -> Void

    @State private var isRunning = false

    var body: some View {
        Button {
            // Ignore repeat presses while running, but stay enabled: a disabled button drops
            // keyboard focus, and keyboard users would have to find their place again.
            guard !isRunning else { return }
            Task { @MainActor in
                isRunning = true
                await action()
                isRunning = false
            }
        } label: {
            HStack(spacing: DesignTokens.Spacing.s2) {
                if isRunning {
                    ProgressView().controlSize(.small)
                } else if let systemName {
                    Image(systemName: systemName)
                }
                Text(isRunning ? "Working…" : title)
            }
        }
        .butlerButton(variant)
        .accessibilityValue(isRunning ? "Working" : "")
        .accessibilityHint(isRunning ? "Butler is working" : "")
    }
}

struct ButlerCard<Content: View>: View {
    var padding: CGFloat = DesignTokens.Spacing.s4
    let content: Content

    init(padding: CGFloat = DesignTokens.Spacing.s4, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            // On glass a card is a quiet tint with a hairline, not a white slab.
            .background(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous)
                    .fill(Glass.ink.opacity(0.035))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous)
                    .strokeBorder(Glass.line, lineWidth: ButlerStyle.increaseContrast ? 1.5 : 0.5)
            )
    }
}

enum ButlerStatusTone {
    case neutral
    case active
    case success
    case warning
    case danger

    var color: Color {
        switch self {
        case .neutral: ButlerStyle.textSecondary
        case .active: ButlerStyle.accent
        case .success: ButlerStyle.success
        case .warning: ButlerStyle.warning
        case .danger: ButlerStyle.danger
        }
    }
}

struct ButlerStatusPill: View {
    let title: String
    let systemName: String
    var tone: ButlerStatusTone = .neutral

    var body: some View {
        Label(title, systemImage: systemName)
            .font(ButlerStyle.caption.weight(.medium))
            .foregroundStyle(tone.color)
            .padding(.horizontal, DesignTokens.Spacing.s2)
            .frame(minHeight: DesignTokens.Size.minTarget - DesignTokens.Spacing.s1)
            .background(Capsule().fill(tone.color.opacity(0.1)))
            .accessibilityElement(children: .combine)
    }
}

struct ButlerSectionHeader: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s2) {
            Text(title)
                .font(ButlerStyle.heading)
                .foregroundStyle(ButlerStyle.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle)
                    .font(ButlerStyle.body)
                    .foregroundStyle(ButlerStyle.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct ButlerEmptyState: View {
    let systemName: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: DesignTokens.Spacing.s3) {
            Image(systemName: systemName)
                .font(ButlerStyle.display)
                .foregroundStyle(ButlerStyle.accent)
                .accessibilityHidden(true)
            Text(title).font(ButlerStyle.heading)
            Text(message)
                .font(ButlerStyle.body)
                .foregroundStyle(ButlerStyle.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            if let actionTitle, let action {
                Button(actionTitle, action: action).butlerButton(.secondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 280)
        .padding(DesignTokens.Spacing.s6)
        .accessibilityElement(children: .contain)
    }
}

struct ButlerSidebarItem: View {
    let title: String
    let systemName: String
    let isSelected: Bool
    var badge: String? = nil
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: DesignTokens.Spacing.s3) {
                Image(systemName: systemName)
                    .frame(width: DesignTokens.Spacing.s4)
                    .foregroundStyle(isSelected ? ButlerStyle.accent : ButlerStyle.textSecondary)
                Text(title).font(ButlerStyle.body.weight(isSelected ? .semibold : .regular))
                Spacer()
                if let badge {
                    Text(badge)
                        .font(ButlerStyle.caption.monospacedDigit())
                        .foregroundStyle(ButlerStyle.onAccent)
                        .padding(.horizontal, DesignTokens.Spacing.s2)
                        .padding(.vertical, DesignTokens.Spacing.s1 / 2)
                        .background(Capsule().fill(ButlerStyle.accent))
                }
            }
            .foregroundStyle(ButlerStyle.textPrimary)
            .padding(.horizontal, DesignTokens.Spacing.s3)
            .frame(minHeight: DesignTokens.Size.controlHeight)
            .background(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous)
                    .fill(isSelected ? ButlerStyle.accent.opacity(0.13) : ButlerStyle.accent.opacity(isHovering ? 0.06 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(reduceMotion ? nil : ButlerStyle.animation(DesignTokens.Motion.fast), value: isHovering)
        .animation(reduceMotion ? nil : ButlerStyle.animation(DesignTokens.Motion.fast), value: isSelected)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct ButlerKeyHint: View {
    let key: String

    var body: some View {
        Text(key)
            .font(ButlerStyle.caption)
            .foregroundStyle(ButlerStyle.textSecondary)
            .padding(.horizontal, DesignTokens.Spacing.s1)
            .padding(.vertical, DesignTokens.Spacing.s1 / 2)
            .background(ButlerStyle.textSecondary.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.sm, style: .continuous))
            .accessibilityHidden(true)
    }
}

#if DEBUG
#Preview("Butler primitives") {
    VStack(alignment: .leading, spacing: DesignTokens.Spacing.s4) {
        ButlerSectionHeader(title: "A quiet workflow studio", subtitle: "Semantic controls shared by the console and panel.")
        ButlerStatusPill(title: "Ready to review", systemName: "checkmark.circle", tone: .success)
        ButlerCard {
            Text("Reusable content surface").font(ButlerStyle.body)
        }
        HStack {
            Button("Continue") {}.butlerButton(.primary)
            Button("Back") {}.butlerButton(.secondary)
            ButlerIconButton(systemName: "gearshape", label: "Settings") {}
        }
    }
    .padding(DesignTokens.Spacing.s6)
    .frame(width: 520)
    .background(ButlerStyle.surface)
}
#endif
