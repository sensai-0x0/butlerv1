import SwiftUI

/// Decisions rise from the bottom as a sheet over a light scrim. Clicking the scrim or pressing
/// Escape cancels; the confirm button is the default action.
struct GlassSheetLayer: View {
    @ObservedObject var state: GlassPanelState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if state.sheet != nil {
                Color.black.opacity(0.18)
                    .contentShape(Rectangle())
                    .onTapGesture { state.dismissSheet() }
                    .transition(.opacity)
                    .accessibilityHidden(true)
            }
            if let sheet = state.sheet {
                card(sheet)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Glass.move(reduceMotion), value: state.sheet?.id)
    }

    private func card(_ sheet: GlassSheet) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(sheet.title).font(Glass.offer).foregroundStyle(Glass.ink)
            if !sheet.message.isEmpty {
                Text(sheet.message).font(Glass.body).foregroundStyle(Glass.ink2)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                Spacer()
                Button(sheet.cancelTitle) { state.dismissSheet() }
                    .glassButton(.ghost)
                    .keyboardShortcut(.cancelAction)
                Button(sheet.confirmTitle) { state.confirmSheet() }
                    .glassButton(sheet.tone == .danger ? .danger : .primary)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 6)
        }
        .padding(16)
        .frame(maxWidth: 420, alignment: .leading)
        .background(GlassPane(cornerRadius: 12, solid: true).shadow(color: .black.opacity(0.2), radius: 20, y: -4))
        .padding(8)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityLabel(sheet.title)
    }
}

/// A dark pill at the bottom that confirms what just happened, with Undo when possible.
struct GlassToastLayer: View {
    @ObservedObject var state: GlassPanelState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack {
            Spacer()
            if let toast = state.toast {
                HStack(spacing: 12) {
                    Text(toast.text).font(Glass.body).lineLimit(1)
                    if toast.canUndo {
                        Button("Undo") { state.undoToast() }
                            .font(Glass.button)
                            .buttonStyle(.plain)
                            .underline()
                            .keyboardShortcut("z", modifiers: .command)
                    }
                }
                .foregroundStyle(scheme == .dark ? Color(red: 0.09, green: 0.125, blue: 0.106) : Color(white: 0.95))
                .padding(.leading, 14)
                .padding(.trailing, toast.canUndo ? 10 : 14)
                .frame(height: 34)
                .background(Capsule().fill(Glass.ink).shadow(color: .black.opacity(0.25), radius: 12, y: 8))
                .padding(.bottom, 12)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .frame(maxWidth: .infinity)
        .animation(Glass.pop(reduceMotion), value: state.toast?.id)
        .onChange(of: state.toast?.id) { _, _ in
            // Toasts confirm what just happened; VoiceOver users hear it too.
            if let toast = state.toast {
                AccessibilityNotification.Announcement(toast.canUndo ? "\(toast.text). Undo available." : toast.text).post()
            }
        }
        .allowsHitTesting(state.toast != nil)
    }
}
