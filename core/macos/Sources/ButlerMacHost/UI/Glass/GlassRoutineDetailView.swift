import ButlerCore
import SwiftUI

/// One routine: its name, exactly what it touches, its steps, an optional daily time, Run, and Forget.
/// Scope edits leave `confirmedScopeHash` alone, so the next run asks again.
struct GlassRoutineDetailView: View {
    let services: GlassServices
    let routineID: String
    @ObservedObject var state: GlassPanelState
    @ObservedObject var library: RoutineLibrary

    @State private var name = ""
    @State private var scheduled = false
    @State private var time = Date()

    init(services: GlassServices, routineID: String) {
        self.services = services
        self.routineID = routineID
        state = services.state
        library = services.library
    }

    private var routine: Routine? { library.routines.first { $0.id == routineID } }

    var body: some View {
        VStack(spacing: 0) {
            GlassViewHeader(backTitle: state.navigation.backTitle, title: nil, onBack: state.back)
            if let routine {
                ScrollView { content(routine) }
                GlassHairline(inset: 0)
                HStack(spacing: 6) {
                    Button("Forget this routine") { askForget(routine) }.glassButton(.dangerText)
                    Spacer()
                    Button(ButlerCopy.routineRun) {
                        save(routine)
                        services.runner.start(draft(of: routine))
                        state.back()
                    }
                    .glassButton(.primary)
                    .keyboardShortcut(.defaultAction)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            } else {
                GlassEmpty(title: "This routine is gone", detail: "It was forgotten or replaced.",
                           actionTitle: "Back to Routines", action: state.back)
                Spacer(minLength: 0)
            }
        }
        .onAppear { if let routine { load(routine) } }
    }

    private func content(_ routine: Routine) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Routine name", text: $name)
                .textFieldStyle(.plain)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Glass.ink)
                .onSubmit { save(routine) }
                .accessibilityLabel("Routine name")
            Text(GlassRoutinesView.meta(routine)).font(Glass.status).foregroundStyle(Glass.ink2)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(routine.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(index + 1)").font(Glass.micro).foregroundStyle(Glass.onEnso)
                            .frame(width: 16, height: 16).background(Circle().fill(Glass.enso))
                        Text(step.summary).font(Glass.body).foregroundStyle(Glass.ink).lineLimit(3)
                        Spacer(minLength: 4)
                        if routine.steps.count > 1 {
                            Button { removeStep(index, of: routine) } label: {
                                Image(systemName: "minus.circle").foregroundStyle(Glass.ink2)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove step: \(step.summary)")
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Touches").font(Glass.status).foregroundStyle(Glass.ink2)
                Text(routine.scope.apps.isEmpty ? "No other apps" : routine.scope.apps.joined(separator: ", "))
                    .font(Glass.body).foregroundStyle(Glass.ink)
                if !routine.scope.fields.isEmpty {
                    Text(routine.scope.fields.joined(separator: ", ")).font(Glass.status).foregroundStyle(Glass.ink2)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Glass.hover))
            GlassToggleRow(title: "Run every day",
                           detail: scheduled ? "Butler offers it at this time" : "Off. Butler offers it when you’re in the app",
                           isOn: $scheduled)
                .padding(.horizontal, -16)
            if scheduled {
                DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .fixedSize()
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 12)
        .onChange(of: scheduled) { _, _ in save(routine) }
        .onChange(of: time) { _, _ in if scheduled { save(routine) } }
    }

    private func load(_ routine: Routine) {
        name = routine.name
        scheduled = routine.schedule != nil
        if let schedule = routine.schedule {
            time = Calendar.current.date(bySettingHour: schedule.hour, minute: schedule.minute, second: 0, of: Date()) ?? Date()
        }
    }

    private func draft(of routine: Routine) -> Routine {
        var copy = routine
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        copy.name = trimmed.isEmpty ? routine.name : trimmed
        if scheduled {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
            copy.schedule = RoutineSchedule(hour: parts.hour ?? 9, minute: parts.minute ?? 0)
        } else {
            copy.schedule = nil
        }
        return copy
    }

    private func save(_ routine: Routine) {
        let next = draft(of: routine)
        guard next != routine else { return }
        Task { await library.save(next) }
    }

    private func removeStep(_ index: Int, of routine: Routine) {
        var next = draft(of: routine)
        next.steps.remove(at: index)
        Task { await library.save(next) }
    }

    /// Forgetting can be undone for a few seconds: the toast's Undo saves the routine back.
    private func askForget(_ routine: Routine) {
        state.present(GlassSheet(
            title: "Forget this routine?",
            message: "Butler stops offering “\(routine.name)” and deletes it from this Mac. You can undo for a few seconds.",
            confirmTitle: "Forget routine", tone: .danger
        ) { [library, state] in
            Task { await library.delete(routine) }
            state.back()
            state.showToast("Forgot “\(routine.name)”") {
                Task { await library.save(routine) }
            }
        })
    }
}
