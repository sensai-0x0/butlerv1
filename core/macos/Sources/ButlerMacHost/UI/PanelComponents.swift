import SwiftUI

/// Native counterparts of the Chrome popup's components. Same tokens (ButlerTheme, generated
/// from shared/design/tokens.json), same shapes, so both surfaces read as one product.

enum PanelFont {
    static let title = Font.system(size: ButlerTheme.TextSize.title, weight: .semibold)
    static let body = Font.system(size: ButlerTheme.TextSize.body)
    static let bodyMedium = Font.system(size: ButlerTheme.TextSize.body, weight: .medium)
    static let caption = Font.system(size: ButlerTheme.TextSize.caption)
    static let key = Font.system(size: ButlerTheme.TextSize.key, weight: .medium)
}

/// Butler's signature: a workflow drawn as beads on a thread, one per site.
struct BeadThread: View {
    var count: Int
    var live: Bool
    var named: Bool = true
    var maxBeads: Int = 6

    private let gap: CGFloat = 11
    private let radius: CGFloat = 3
    private let lastRadius: CGFloat = 4.5

    var body: some View {
        let shown = max(1, min(count, maxBeads))
        let width = CGFloat(shown - 1) * gap + lastRadius * 2 + 2
        let tone = named ? ButlerTheme.listen : ButlerTheme.muted
        Canvas { context, size in
            let y = size.height / 2
            var line = Path()
            line.move(to: CGPoint(x: lastRadius, y: y))
            line.addLine(to: CGPoint(x: size.width - lastRadius, y: y))
            context.stroke(line, with: .color(ButlerTheme.line), lineWidth: 1.5)
            for i in 0..<shown {
                let last = i == shown - 1
                let r = last ? lastRadius : radius
                let center = CGPoint(x: lastRadius + 1 + CGFloat(i) * gap, y: y)
                let bead = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
                context.fill(bead, with: .color(last && live ? tone : ButlerTheme.surface))
                context.stroke(bead, with: .color(tone), lineWidth: 1.5)
            }
        }
        .frame(width: width, height: 12)
        .accessibilityHidden(true)
    }
}

/// Open ring echoing the enso logo; the "listening" glyph on both surfaces.
struct Enso: View {
    var color: Color = ButlerTheme.listen
    var body: some View {
        Circle()
            .trim(from: 0, to: 0.84)
            .stroke(color, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
            .rotationEffect(.degrees(115))
            .frame(width: 9, height: 9)
            .accessibilityHidden(true)
    }
}

/// What Butler is doing, mirrored from Chrome's mode dial.
struct StatusPill: View {
    enum State: Equatable {
        case listening
        case building(steps: Int)
        case paused
        case idle
    }

    var state: State

    var body: some View {
        HStack(spacing: 6) {
            switch state {
            case .listening:
                Enso()
                Text("Listening")
            case let .building(steps):
                Circle().fill(ButlerTheme.onAccent).frame(width: 7, height: 7)
                Text(steps > 0 ? "Building \(steps)" : "Building").monospacedDigit()
            case .paused:
                Text("Paused")
            case .idle:
                Enso(color: ButlerTheme.muted)
                Text("Waiting for Chrome")
            }
        }
        .font(PanelFont.caption.weight(.medium))
        .foregroundStyle(foreground)
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(Capsule().fill(background))
        .overlay(Capsule().strokeBorder(border, lineWidth: 1.5))
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: state)
        .accessibilityElement(children: .combine)
    }

    private var foreground: Color {
        if case .building = state { return ButlerTheme.onAccent }
        return state == .paused || state == .idle ? ButlerTheme.muted : ButlerTheme.ink
    }

    private var background: Color {
        if case .building = state { return ButlerTheme.record }
        return ButlerTheme.raised
    }

    private var border: Color {
        switch state {
        case .listening: ButlerTheme.listen
        case .building: ButlerTheme.record
        case .paused, .idle: ButlerTheme.line
        }
    }
}

struct Kbd: View {
    var text: String
    var body: some View {
        Text(text)
            .font(PanelFont.key)
            .foregroundStyle(ButlerTheme.muted)
            .frame(minWidth: 18, minHeight: 18)
            .padding(.horizontal, 2)
            .background(RoundedRectangle(cornerRadius: 5).fill(ButlerTheme.surface))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(ButlerTheme.line))
            .accessibilityHidden(true)
    }
}

struct SectionLabel: View {
    var title: String
    var body: some View {
        Text(title)
            .font(PanelFont.caption)
            .foregroundStyle(ButlerTheme.muted)
            .padding(.horizontal, ButlerTheme.Space.sm)
            .padding(.top, ButlerTheme.Space.sm)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A list row: leading glyph, title, subtitle, trailing accessory. Hover raises it.
struct PanelRow<Leading: View>: View {
    var title: String
    var subtitle: String?
    var accessory: String?
    var emphasised: Bool = true
    var action: (() -> Void)?
    @ViewBuilder var leading: () -> Leading
    @State private var hovering = false

    var body: some View {
        let content = HStack(spacing: ButlerTheme.Space.md) {
            if Leading.self != EmptyView.self {
                leading().frame(width: 66, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(emphasised ? PanelFont.bodyMedium : PanelFont.body)
                    .foregroundStyle(emphasised ? ButlerTheme.ink : ButlerTheme.muted)
                if let subtitle {
                    Text(subtitle).font(PanelFont.caption).foregroundStyle(ButlerTheme.muted)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 4)
            if let accessory {
                Text(accessory).font(PanelFont.caption).foregroundStyle(ButlerTheme.muted).monospacedDigit()
            }
        }
        .padding(.horizontal, ButlerTheme.Space.sm)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: ButlerTheme.Radius.md).fill(hovering ? ButlerTheme.raised : .clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }

        if let action {
            Button(action: action) { content }.buttonStyle(.plain)
        } else {
            content.accessibilityElement(children: .combine)
        }
    }
}

/// On/off row matching the popup's Switch: the whole row is the target.
struct ToggleRow: View {
    var label: String
    var description: String?
    @Binding var isOn: Bool
    var disabled: Bool = false

    var body: some View {
        HStack(spacing: ButlerTheme.Space.md) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(PanelFont.bodyMedium).foregroundStyle(ButlerTheme.ink)
                if let description {
                    Text(description).font(PanelFont.caption).foregroundStyle(ButlerTheme.muted)
                }
            }
            Spacer(minLength: 0)
            Toggle(label, isOn: $isOn).labelsHidden()
        }
        .toggleStyle(.switch)
        .tint(ButlerTheme.ink)
        .controlSize(.small)
        .disabled(disabled)
        .padding(.horizontal, ButlerTheme.Space.sm)
        .padding(.vertical, 6)
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    var tone: Color = ButlerTheme.ink
    var foreground: Color = ButlerTheme.surface

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(PanelFont.bodyMedium)
            .foregroundStyle(foreground)
            .padding(.horizontal, ButlerTheme.Space.md)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: ButlerTheme.Radius.sm).fill(tone))
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(PanelFont.body)
            .foregroundStyle(ButlerTheme.muted)
            .padding(.horizontal, ButlerTheme.Space.sm)
            .frame(height: 28)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// Raycast-style action bar: connection on the left, keyboard hints on the right.
struct FooterBar: View {
    var connected: Bool
    var statusText: String
    var primaryHint: String?
    var actionsOpen: Bool
    var onToggleActions: () -> Void

    var body: some View {
        HStack(spacing: ButlerTheme.Space.sm) {
            Circle()
                .fill(connected ? ButlerTheme.listen : ButlerTheme.line)
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)
            Text(statusText)
                .font(PanelFont.caption)
                .foregroundStyle(ButlerTheme.muted)
                .lineLimit(1)
            Spacer()
            if let primaryHint {
                HStack(spacing: 4) {
                    Text(primaryHint).font(PanelFont.caption).foregroundStyle(ButlerTheme.ink)
                    Kbd(text: "↵")
                }
            }
            Button(action: onToggleActions) {
                HStack(spacing: 4) {
                    Text(actionsOpen ? "Done" : "Actions").font(PanelFont.caption).foregroundStyle(ButlerTheme.ink)
                    Kbd(text: "⌘")
                    Kbd(text: "K")
                }
            }
            .buttonStyle(.plain)
            .keyboardShortcut("k", modifiers: .command)
            .accessibilityLabel(actionsOpen ? "Close actions" : "Open actions")
        }
        .padding(.horizontal, ButlerTheme.Space.md)
        .frame(height: 34)
        .background(ButlerTheme.raised)
        .overlay(alignment: .top) { Rectangle().fill(ButlerTheme.line).frame(height: 1) }
    }
}
