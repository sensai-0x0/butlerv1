import SwiftUI

/// Errors and confirmations for Guided Goals, pinned below the Studio's scroll view so a result
/// from a control far down the page is never off-screen. The view model also announces each one
/// to VoiceOver. Each message can be dismissed; a confirmation clears on the next action.
struct GoalMessageBar: View {
    @ObservedObject var goals: GoalsViewModel

    var body: some View {
        if goals.errorMessage != nil || goals.infoMessage != nil {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s2) {
                if let error = goals.errorMessage {
                    row(error, systemName: "exclamationmark.triangle", tone: ButlerStyle.warning) {
                        goals.errorMessage = nil
                    }
                }
                if let info = goals.infoMessage {
                    row(info, systemName: "checkmark.circle", tone: ButlerStyle.success) {
                        goals.infoMessage = nil
                    }
                }
            }
            .padding(.horizontal, DesignTokens.Spacing.s6)
            .padding(.vertical, DesignTokens.Spacing.s3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ButlerStyle.raised)
            .overlay(alignment: .top) { Divider().overlay(ButlerStyle.line) }
        }
    }

    private func row(_ text: String, systemName: String, tone: Color, dismiss: @escaping () -> Void) -> some View {
        HStack(spacing: DesignTokens.Spacing.s2) {
            Label(text, systemImage: systemName)
                .font(ButlerStyle.body).foregroundStyle(tone)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            ButlerIconButton(systemName: "xmark", label: "Dismiss message", action: dismiss)
        }
    }
}
