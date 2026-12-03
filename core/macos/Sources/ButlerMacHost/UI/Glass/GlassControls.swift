import SwiftUI

/// The switch from the system sheet: 32 by 20, the knob springs across, enso green when on.
struct GlassSwitch: View {
    let label: String
    @Binding var isOn: Bool
    var disabled = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            withAnimation(Glass.pop(reduceMotion)) { isOn.toggle() }
        } label: {
            Capsule()
                .fill(isOn ? Glass.enso : Glass.line.opacity(1.6))
                .frame(width: 32, height: 20)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle()
                        .fill(.white)
                        .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
                        .frame(width: 16, height: 16)
                        .padding(2)
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
        .help(label)
    }
}

enum GlassButtonKind {
    case primary, ghost, danger, dangerText, record, recordText, link
}

/// Buttons are 26 points tall with a 7 point radius, and press down with a small pop.
struct GlassButtonStyle: ButtonStyle {
    let kind: GlassButtonKind
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Glass.button)
            .foregroundStyle(foreground)
            .padding(.horizontal, kind == .link ? 0 : 12)
            .frame(minHeight: kind == .link ? nil : 26)
            .background(
                RoundedRectangle(cornerRadius: Glass.buttonRadius, style: .continuous).fill(fill)
            )
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(isEnabled ? 1 : 0.45)
            .animation(Glass.pop(reduceMotion), value: configuration.isPressed)
            .onHover { hovering = $0 }
    }

    private var foreground: Color {
        switch kind {
        case .primary: Glass.onEnso
        case .danger, .record: Glass.onEnso
        case .ghost: Glass.ink
        case .dangerText: Glass.danger
        case .recordText: Glass.record
        case .link: Glass.enso
        }
    }

    private var fill: Color {
        switch kind {
        case .primary: Glass.enso.opacity(hovering ? 0.9 : 1)
        case .danger: Glass.danger
        case .record: Glass.record
        case .ghost, .dangerText, .recordText: hovering ? Glass.hover : .clear
        case .link: .clear
        }
    }
}

extension View {
    func glassButton(_ kind: GlassButtonKind) -> some View {
        buttonStyle(GlassButtonStyle(kind: kind))
    }
}

/// A navigation row: label, a quiet count and a chevron.
struct GlassNavRow: View {
    let title: String
    var count: String?
    var systemImage: String?
    var selected = false
    var chevron = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 12))
                        .foregroundStyle(selected ? Glass.enso : Glass.ink2)
                        .frame(width: 16)
                }
                Text(title).font(Glass.rowTitle).foregroundStyle(Glass.ink)
                Spacer(minLength: 8)
                if let count, !count.isEmpty {
                    Text(count).font(Glass.count).foregroundStyle(Glass.ink2)
                }
                if chevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Glass.ink2.opacity(0.7))
                }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 36)
            .contentShape(Rectangle())
            .glassHover(selected: selected)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(count.map { $0.isEmpty ? title : "\(title), \($0)" } ?? title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A setting with its plain-language consequence underneath and a switch on the right.
struct GlassToggleRow: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool
    var disabled = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Glass.rowStrong).foregroundStyle(Glass.ink)
                Text(detail).font(Glass.status).foregroundStyle(Glass.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            GlassSwitch(label: title, isOn: $isOn, disabled: disabled)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .opacity(disabled ? 0.6 : 1)
    }
}

/// The header of a deeper view: a back button naming where it returns to, and the view's title.
struct GlassViewHeader: View {
    let backTitle: String?
    let title: String?
    let onBack: () -> Void
    var trailing: AnyView?

    var body: some View {
        HStack(spacing: 4) {
            if let backTitle {
                Button(action: onBack) {
                    HStack(spacing: 2) {
                        Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                        Text(backTitle).font(Glass.body)
                    }
                    .foregroundStyle(Glass.enso)
                    .padding(.leading, 4)
                    .padding(.trailing, 8)
                    .frame(height: 28)
                    .glassHover(radius: Glass.buttonRadius)
                }
                .buttonStyle(.plain)
                .keyboardShortcut("[", modifiers: .command)
                .accessibilityLabel("Back to \(backTitle)")
            }
            if let title {
                Text(title).font(Glass.heading).foregroundStyle(Glass.ink).lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer()
            if let trailing { trailing }
        }
        .padding(.leading, 6)
        .padding(.trailing, 10)
        .frame(height: 44)
    }
}

struct GlassHairline: View {
    var inset: CGFloat = 14
    var body: some View {
        Rectangle().fill(Glass.line).frame(height: 1).padding(.horizontal, inset)
    }
}

struct GlassSectionLabel: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Glass.ink2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

/// An empty screen is an invitation to act: what is missing, and the one thing to do about it.
struct GlassEmpty: View {
    let title: String
    let detail: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Glass.heading).foregroundStyle(Glass.ink)
            Text(detail).font(Glass.body).foregroundStyle(Glass.ink2)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                Button(actionTitle, action: action).glassButton(.primary).padding(.top, 6)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 28)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A thin progress bar that springs to its value.
struct GlassProgress: View {
    let fraction: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Glass.line)
                Capsule().fill(Glass.enso).frame(width: geo.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: 3)
        .animation(Glass.move(reduceMotion), value: fraction)
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue("\(Int((fraction * 100).rounded())) percent")
    }
}
