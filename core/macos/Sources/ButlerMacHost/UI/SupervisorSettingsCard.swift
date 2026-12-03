import ButlerCore
import SwiftUI

/// Settings for the Supervisor (S4): off by default, needs cloud inference to be on, explains what it receives.
struct SupervisorSettingsCard: View {
    @ObservedObject var supervisor: SupervisorController
    let cloudEnabled: Bool

    private var statusText: String {
        switch supervisor.status {
        case .off: cloudEnabled ? ButlerCopy.supervisorStatusOff : ButlerCopy.supervisorStatusNeedsCloud
        case .starting: ButlerCopy.supervisorStatusStarting
        case .running: ButlerCopy.supervisorStatusRunning(count: supervisor.delivered.formatted())
        case .failed(let reason): reason
        case .unavailableInThisBuild: ButlerCopy.supervisorStatusUnavailable
        }
    }

    /// What the chosen mode lets the Supervisor do, in plain words (S9 UX review).
    nonisolated static func explanation(_ autonomy: SupervisorController.Autonomy) -> String {
        switch autonomy {
        case .reflect: ButlerCopy.supervisorModeReflectDetail
        case .experiment: ButlerCopy.supervisorModeExperimentDetail
        case .governed: ButlerCopy.supervisorModeGovernedDetail
        }
    }

    var body: some View {
        ButlerCard {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
                SettingsHeading(title: ButlerCopy.supervisorHeading, systemName: "eye.trianglebadge.exclamationmark")
                Toggle(isOn: $supervisor.enabled) {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                        Text(ButlerCopy.supervisorToggle).font(ButlerStyle.title)
                        Text(ButlerCopy.supervisorExplainer)
                            .font(ButlerStyle.caption)
                            .foregroundStyle(ButlerStyle.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.switch)
                .accessibilityHint(ButlerCopy.supervisorExplainer)
                Picker(ButlerCopy.supervisorModeLabel, selection: $supervisor.autonomy) {
                    Text(ButlerCopy.supervisorModeReflect).tag(SupervisorController.Autonomy.reflect)
                    Text(ButlerCopy.supervisorModeExperiment).tag(SupervisorController.Autonomy.experiment)
                    Text(ButlerCopy.supervisorModeGoverned).tag(SupervisorController.Autonomy.governed)
                }
                .disabled(!supervisor.enabled)
                Text(Self.explanation(supervisor.autonomy))
                    .font(ButlerStyle.caption)
                    .foregroundStyle(ButlerStyle.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(Self.explanation(supervisor.autonomy))
                Text(statusText)
                    .font(ButlerStyle.caption)
                    .foregroundStyle(ButlerStyle.textSecondary)
                    .accessibilityLabel(statusText)
            }
        }
    }
}
