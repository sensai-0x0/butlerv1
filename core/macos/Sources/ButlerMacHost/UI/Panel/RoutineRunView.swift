import ButlerCore
import SwiftUI

/// Exactly which apps, fields and actions a routine touches (docs/butler-uiux.md "Ambient-first").
struct RoutineScopeView: View {
    let scope: RoutineScope

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s2) {
            group(ButlerCopy.routineApps, scope.apps)
            if !scope.fields.isEmpty { group(ButlerCopy.routineFields, scope.fields) }
            VStack(alignment: .leading, spacing: 2) {
                Text(ButlerCopy.routineActions).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                ForEach(Array(scope.actions.enumerated()), id: \.offset) { index, action in
                    Text("\(index + 1). \(action)").font(ButlerStyle.body)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func group(_ title: String, _ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
            Text(items.isEmpty ? "—" : items.joined(separator: ", ")).font(ButlerStyle.body)
        }
    }
}

/// The runner's confirmation, consent, progress and result states.
struct RoutineRunView: View {
    @ObservedObject var runner: RoutineRunner

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
            switch runner.phase {
            case .idle:
                EmptyView()
            case let .confirmScope(routine, firstRun):
                Text(routine.name).font(ButlerStyle.title)
                Text(firstRun ? ButlerCopy.routineFirstRun : ButlerCopy.routineScopeChanged)
                    .font(ButlerStyle.body).foregroundStyle(firstRun ? ButlerStyle.textSecondary : ButlerStyle.warning)
                    .fixedSize(horizontal: false, vertical: true)
                RoutineScopeView(scope: routine.scope)
                buttons(primary: ButlerCopy.routineApprove, action: runner.approveScope)
            case .confirmEventControl:
                Text(ButlerCopy.permissionEventsTitle).font(ButlerStyle.title).fixedSize(horizontal: false, vertical: true)
                Text(ButlerCopy.permissionEventsBody).font(ButlerStyle.body).foregroundStyle(ButlerStyle.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                buttons(primary: ButlerCopy.eventsAllow, action: runner.approveEventControl)
            case let .running(routine, step):
                Text(routine.name).font(ButlerStyle.title)
                HStack(spacing: DesignTokens.Spacing.s2) {
                    ProgressView().controlSize(.small)
                    Text(step).font(ButlerStyle.body).foregroundStyle(ButlerStyle.textSecondary)
                }
            case let .finished(routine, output):
                Label(ButlerCopy.routineRan(name: routine.name), systemImage: "checkmark.circle")
                    .font(ButlerStyle.body).foregroundStyle(ButlerStyle.success)
                if !output.isEmpty {
                    ScrollView { Text(output).font(ButlerStyle.body).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(maxHeight: 200)
                }
                Button(ButlerCopy.actionDismiss, action: runner.cancel).butlerButton(.secondary)
            case let .failed(routine, reason):
                Text(routine.name).font(ButlerStyle.title)
                Text(reason).font(ButlerStyle.body).foregroundStyle(ButlerStyle.danger).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(ButlerCopy.actionRetry) { runner.start(routine) }.butlerButton(.primary)
                    Button(ButlerCopy.actionDismiss, action: runner.cancel).butlerButton(.ghost)
                }
            }
        }
    }

    private func buttons(primary: String, action: @escaping () -> Void) -> some View {
        HStack {
            Spacer()
            Button(ButlerCopy.actionCancel, action: runner.cancel)
                .butlerButton(.ghost)
                .keyboardShortcut(.cancelAction)
            Button(primary, action: action)
                .butlerButton(.primary)
                .keyboardShortcut(.defaultAction)
        }
    }
}
