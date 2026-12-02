import ButlerCore
import SwiftUI

/// Confirmation for any change to external state (task-uiux 3.5). Names the exact effect
/// and scope, previews the change, and ignores Return for 300 ms so a held key cannot confirm.
struct ConfirmationView: View {
    static let returnGuard: Duration = .milliseconds(300)

    let title: String
    let scope: String
    let segments: [DiffSegment]
    let destructive: Bool
    let onConfirm: () -> Void
    let onCancel: () -> Void

    @State private var armed = false

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
            Text(title).font(ButlerStyle.title).foregroundStyle(ButlerStyle.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text(scope).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
            ScrollView { DiffView(segments: segments) }.frame(maxHeight: 200)
            HStack {
                Spacer()
                if destructive {
                    Button(ButlerCopy.actionCancel, action: onCancel).keyboardShortcut(.defaultAction)
                    Button(ButlerCopy.actionApply, role: .destructive, action: onConfirm).disabled(!armed)
                } else {
                    Button(ButlerCopy.actionCancel, action: onCancel).keyboardShortcut(.cancelAction)
                    Button(ButlerCopy.actionApply, action: onConfirm)
                        .keyboardShortcut(armed ? .defaultAction : nil)
                }
            }
        }
        .padding(DesignTokens.Spacing.s4)
        .frame(width: DesignTokens.Size.cardMaxWidth)
        .background(ButlerSurface(cornerRadius: DesignTokens.Radius.lg))
        .padding(8)
        .task {
            try? await Task.sleep(for: Self.returnGuard)
            armed = true
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}
