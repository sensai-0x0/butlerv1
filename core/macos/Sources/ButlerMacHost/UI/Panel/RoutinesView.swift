import ButlerCore
import SwiftUI

/// Local routine library with progressive disclosure for run history and Chrome drafts.
struct RoutinesView: View {
    @ObservedObject var library: RoutineLibrary
    @ObservedObject var runner: RoutineRunner
    @State private var selectedID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s4) {
            if runner.phase != .idle {
                ButlerCard {
                    RoutineRunView(runner: runner)
                }
            } else if let routine = library.routines.first(where: { $0.id == selectedID }) {
                RoutineEditor(routine: routine, library: library, runner: runner) { selectedID = nil }
            } else {
                list
                if !library.chromeDrafts.isEmpty {
                    ButlerCard {
                        ChromeDraftsSection(library: library)
                    }
                }
                if !library.history.isEmpty {
                    HistorySection(library: library)
                }
            }
        }
    }

    @ViewBuilder private var list: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
            HStack {
                Text("Saved routines").font(ButlerStyle.title)
                Spacer()
                if !library.routines.isEmpty {
                    Text("\(library.routines.count)")
                        .font(ButlerStyle.caption.monospacedDigit())
                        .foregroundStyle(ButlerStyle.textSecondary)
                }
            }
            if library.routines.isEmpty {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.s2) {
                    Image(systemName: "square.stack.3d.up")
                        .font(ButlerStyle.display)
                        .foregroundStyle(ButlerStyle.accent)
                        .accessibilityHidden(true)
                    Text(ButlerCopy.routineEmpty)
                        .font(ButlerStyle.body)
                        .foregroundStyle(ButlerStyle.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Complete a command once, then save it as a routine.")
                        .font(ButlerStyle.caption)
                        .foregroundStyle(ButlerStyle.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, DesignTokens.Spacing.s3)
            } else {
                ForEach(library.routines) { routine in
                    Button { selectedID = routine.id } label: {
                        HStack(spacing: DesignTokens.Spacing.s3) {
                            Image(systemName: routine.schedule == nil ? "arrow.triangle.branch" : "clock")
                                .foregroundStyle(ButlerStyle.accent)
                                .frame(width: DesignTokens.Size.minTarget)
                            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                                Text(routine.name)
                                    .font(ButlerStyle.body.weight(.medium))
                                    .foregroundStyle(ButlerStyle.textPrimary)
                                Text(triggerText(routine))
                                    .font(ButlerStyle.caption)
                                    .foregroundStyle(ButlerStyle.textSecondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(ButlerStyle.caption)
                                .foregroundStyle(ButlerStyle.textSecondary)
                        }
                        .padding(DesignTokens.Spacing.s3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(ButlerStyle.raised)
                        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous)
                                .strokeBorder(ButlerStyle.line)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Inspect, edit, or run \(routine.name)")
                }
            }
        }
    }

    private func triggerText(_ routine: Routine) -> String {
        if case let .app(_, name) = routine.trigger { return ButlerCopy.routineTrigger(app: name) }
        if let schedule = routine.schedule {
            return "\(ButlerCopy.routineSchedule) · \(String(format: "%02d:%02d", schedule.hour, schedule.minute))"
        }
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
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s4) {
            HStack {
                ButlerIconButton(systemName: "chevron.left", label: "Back to routines", action: onClose)
                Text("Edit routine").font(ButlerStyle.title)
            }
            TextField("Routine name", text: $name)
                .textFieldStyle(.plain)
                .font(ButlerStyle.body)
                .padding(DesignTokens.Spacing.s3)
                .background(ButlerStyle.raised)
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous)
                        .strokeBorder(ButlerStyle.line)
                )
                .onSubmit(save)

            ButlerCard {
                RoutineScopeView(scope: draft.scope)
            }

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s2) {
                Text("Steps").font(ButlerStyle.label)
                ForEach(Array(routine.steps.enumerated()), id: \.offset) { index, step in
                    HStack(spacing: DesignTokens.Spacing.s2) {
                        Text("\(index + 1).")
                            .font(ButlerStyle.mono)
                            .foregroundStyle(ButlerStyle.textSecondary)
                        Text(step.summary).font(ButlerStyle.caption).lineLimit(2)
                        Spacer()
                        ButlerIconButton(systemName: "minus.circle", label: "Remove step: \(step.summary)") {
                            removeStep(at: index)
                        }
                        .disabled(routine.steps.count == 1)
                    }
                }
            }

            ButlerCard {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
                    Toggle(ButlerCopy.routineSchedule, isOn: $scheduled).toggleStyle(.switch)
                    if scheduled {
                        DatePicker("Run at", selection: $time, displayedComponents: .hourAndMinute)
                    }
                }
            }

            HStack {
                Button(ButlerCopy.routineDelete, role: .destructive) {
                    Task { await library.delete(routine); onClose() }
                }
                .butlerButton(.destructive)
                Spacer()
                Button(ButlerCopy.actionCancel, action: onClose).butlerButton(.ghost)
                Button(ButlerCopy.routineRun) {
                    save()
                    runner.start(draft)
                }
                .butlerButton(.primary)
                .keyboardShortcut(.defaultAction)
            }
        }
        .onAppear(perform: loadFields)
        .onChange(of: scheduled) { _, _ in save() }
        .onChange(of: time) { _, _ in if scheduled { save() } }
    }

    /// Scope edits intentionally leave `confirmedScopeHash` untouched so the next run asks again.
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
        if let schedule = routine.schedule {
            time = Calendar.current.date(bySettingHour: schedule.hour, minute: schedule.minute, second: 0, of: Date()) ?? Date()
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
        DisclosureGroup {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
                Picker(ButlerCopy.historyRetention, selection: Binding(
                    get: { library.retention },
                    set: { next in Task { await library.setRetention(next) } }
                )) {
                    ForEach(HistoryRetention.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .font(ButlerStyle.caption)
                ForEach(library.history.prefix(5)) { entry in
                    Label("\(entry.app): \(entry.summary)", systemImage: "clock")
                        .font(ButlerStyle.caption)
                        .foregroundStyle(ButlerStyle.textSecondary)
                        .lineLimit(1)
                }
                Button(ButlerCopy.historyClear) { Task { await library.clearHistory() } }
                    .butlerButton(.ghost)
            }
            .padding(.top, DesignTokens.Spacing.s2)
        } label: {
            Label("\(ButlerCopy.historyTitle) · \(library.history.count)", systemImage: "clock")
                .font(ButlerStyle.label)
        }
    }
}
