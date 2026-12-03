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
                Text(statusText)
                    .font(ButlerStyle.caption)
                    .foregroundStyle(ButlerStyle.textSecondary)
                    .accessibilityLabel(statusText)
            }
        }
    }
}
