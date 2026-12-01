import ButlerCore
import SwiftUI

/// Routine library: name, edit, schedule, delete, run (task-uiux 6.3), plus history and
/// retention controls (Phase 3).
struct RoutinesView: View {
    @ObservedObject var library: RoutineLibrary
    @ObservedObject var runner: RoutineRunner
    @State private var selectedID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
            if runner.phase != .idle {
                RoutineRunView(runner: runner)
            } else if let routine = library.routines.first(where: { $0.id == selectedID }) {
                RoutineEditor(routine: routine, library: library, runner: runner) { selectedID = nil }
            } else {
                list
                ChromeDraftsSection(library: library)
            }
            Divider()
            HistorySection(library: library)
        }
    }

    @ViewBuilder private var list: some View {
        if library.routines.isEmpty {
            Text(ButlerCopy.routineEmpty).font(ButlerStyle.body).foregroundStyle(ButlerStyle.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            ForEach(library.routines) { routine in
                Button { selectedID = routine.id } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(routine.name).font(ButlerStyle.body).foregroundStyle(ButlerStyle.textPrimary)
                        Text(triggerText(routine)).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func triggerText(_ routine: Routine) -> String {
        if case let .app(_, name) = routine.trigger { return ButlerCopy.routineTrigger(app: name) }
        if let s = routine.schedule { return "\(ButlerCopy.routineSchedule) \(String(format: "%02d:%02d", s.hour, s.minute))" }
        return ButlerCopy.routineTouches(count: "\(routine.scope.apps.count)", actions: "\(routine.steps.count)")
    }
}

private struct RoutineEditor: View {
    let routine: Routine
    @ObservedObject var library: RoutineLibrary
    @ObservedObject var runner: RoutineRunner
    let onClose: () -> Void

    @State private var name = ""
    @State private var scheduled = false
    @State private var time = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
            TextField("Name", text: $name).textFieldStyle(.roundedBorder).onSubmit(save)
            RoutineScopeView(scope: draft.scope)
            ForEach(Array(routine.steps.enumerated()), id: \.offset) { index, step in
                HStack {
                    Text(step.summary).font(ButlerStyle.caption).lineLimit(1)
                    Spacer()
                    Button { removeStep(at: index) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove step: \(step.summary)")
                        .disabled(routine.steps.count == 1)
                }
            }
            Toggle(ButlerCopy.routineSchedule, isOn: $scheduled).toggleStyle(.checkbox)
            if scheduled {
                DatePicker("", selection: $time, displayedComponents: .hourAndMinute).labelsHidden()
            }
            HStack {
                Button(ButlerCopy.routineDelete, role: .destructive) {
                    Task { await library.delete(routine); onClose() }
                }
                Spacer()
                Button(ButlerCopy.actionCancel, action: onClose)
                Button(ButlerCopy.routineRun) {
                    save()
                    runner.start(draft)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .onAppear(perform: loadFields)
        .onChange(of: scheduled) { _, _ in save() }
        .onChange(of: time) { _, _ in if scheduled { save() } }
    }

    /// The routine as currently edited. Editing never touches `confirmedScopeHash`, so any
    /// scope change is caught by `RoutinePolicy.needsConfirmation` on the next run.
    private var draft: Routine {
        var copy = routine
        copy.name = name.trimmingCharacters(in: .whitespaces).isEmpty ? routine.name : name
        if scheduled {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
            copy.schedule = RoutineSchedule(hour: parts.hour ?? 9, minute: parts.minute ?? 0)
        } else {
            copy.schedule = nil
        }
        return copy
    }

    private func loadFields() {
        name = routine.name
        scheduled = routine.schedule != nil
        if let s = routine.schedule {
            time = Calendar.current.date(bySettingHour: s.hour, minute: s.minute, second: 0, of: Date()) ?? Date()
        }
    }

    private func save() {
        let next = draft
        guard next != routine else { return }
        Task { await library.save(next) }
    }

    private func removeStep(at index: Int) {
        var next = draft
        next.steps.remove(at: index)
        Task { await library.save(next) }
    }
}

private struct HistorySection: View {
    @ObservedObject var library: RoutineLibrary

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s2) {
            HStack {
                Text(ButlerCopy.historyTitle).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                Spacer()
                Picker(ButlerCopy.historyRetention, selection: Binding(
                    get: { library.retention },
                    set: { next in Task { await library.setRetention(next) } }
                )) {
                    ForEach(HistoryRetention.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .fixedSize()
            }
            if library.history.isEmpty {
                Text(ButlerCopy.historyEmpty).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
            } else {
                ForEach(library.history.prefix(8)) { entry in
                    Text("\(entry.app): \(entry.summary)").font(ButlerStyle.caption).lineLimit(1)
                }
                Button(ButlerCopy.historyClear) { Task { await library.clearHistory() } }.buttonStyle(.link)
            }
        }
    }
}
