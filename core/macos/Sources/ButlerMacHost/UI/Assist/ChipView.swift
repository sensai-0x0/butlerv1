import ButlerCore
import SwiftUI

/// The default Butler surface: one small pill near the content (task-uiux 3.2).
/// 30 pt high, at most 220 pt wide; appears with a 120 ms fade and 4 pt rise.
struct ChipView: View {
    let style: OfferStyle
    let shortcut: String
    let appName: String
    let onOpen: () -> Void
    let onDisableApp: () -> Void
    /// Replaces the action label, e.g. "Run your Inbox digest routine?".
    var labelOverride: String?

    @State private var shown = false

    private var label: String {
        if let labelOverride { return labelOverride }
        switch style {
        case let .direct(action): return action.title
        case .neutral: return ButlerCopy.chipNeutral
        }
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: DesignTokens.Spacing.s1 + 2) {
                EnsoGlyph()
                Text(label)
                    .font(ButlerStyle.body)
                    .foregroundStyle(ButlerStyle.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, DesignTokens.Spacing.s3)
            .frame(height: DesignTokens.Size.chipHeight)
            .frame(maxWidth: DesignTokens.Size.chipMaxWidth)
            .background(ButlerSurface(cornerRadius: DesignTokens.Radius.sm))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            // Routine chips dismiss the suggestion; selection chips turn Butler off for the app.
            Button(labelOverride == nil ? ButlerCopy.menuDontHelpIn(app: appName) : ButlerCopy.actionDismiss,
                   action: onDisableApp)
        }
        .fixedSize()
        .padding(4)
        .opacity(shown ? 1 : 0)
        .offset(y: shown ? 0 : DesignTokens.Motion.chipRise)
        .onAppear { withAnimation(ButlerStyle.animation(DesignTokens.Motion.fast)) { shown = true } }
        .accessibilityLabel(label)
        .accessibilityHint(ButlerCopy.chipAccessibilityHelp(shortcut: shortcut))
        .accessibilityAddTraits(.isButton)
        .help(ButlerCopy.chipAccessibilityHelp(shortcut: shortcut))
    }
}
