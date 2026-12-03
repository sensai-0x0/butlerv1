import ButlerCore
import SwiftUI

/// Routines Butler can offer, read back in plain words. A running routine widens the panel:
/// its steps on the left, Butler's confirmation and progress on the right.
struct GlassRoutinesView: View {
    let services: GlassServices
    @ObservedObject var state: GlassPanelState
    @ObservedObject var library: RoutineLibrary
    @ObservedObject var runner: RoutineRunner

    init(services: GlassServices) {
        self.services = services
        state = services.state
        library = services.library
        runner = services.runner
    }

    var body: some View {
        VStack(spacing: 0) {
            GlassViewHeader(backTitle: state.navigation.backTitle, title: "Routines", onBack: state.back)
            if runner.phase != .idle {
                GlassRoutineRun(runner: runner)
            } else if library.routines.isEmpty {
                GlassEmpty(title: "No routines yet",
                           detail: "Ask Butler to do something with your selection. When it’s done, save it as a routine and Butler offers it next time you’re in that app.",
                           actionTitle: "Ask Butler") { state.go(.ask) }
                Spacer(minLength: 0)
            } else {
                list
            }
        }
    }

    private var list: some View {
        ScrollView {
            VStack(spacing: 1) {
                ForEach(library.routines) { routine in
                    Button { state.go(.routine(routine.id)) } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(routine.name).font(Glass.rowStrong).foregroundStyle(Glass.ink)
                                Text(Self.meta(routine)).font(Glass.status).foregroundStyle(Glass.ink2)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Glass.ink2.opacity(0.7))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                        .glassHover()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(routine.name), \(Self.meta(routine))")
                }
            }
            .padding(6)
            if !library.history.isEmpty {
                GlassHairline()
                GlassSectionLabel(text: "Recent runs")
                ForEach(library.history.prefix(4)) { entry in
                    Text("\(entry.app): \(entry.summary)").font(Glass.status).foregroundStyle(Glass.ink2)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 3)
                }
                Button(ButlerCopy.historyClear) { Task { await library.clearHistory() } }
                    .glassButton(.ghost)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            }
        }
    }

    static func meta(_ routine: Routine) -> String {
        if case let .app(_, name) = routine.trigger { return ButlerCopy.routineTrigger(app: name) }
        if let schedule = routine.schedule {
            return "Every day at \(String(format: "%02d:%02d", schedule.hour, schedule.minute))"
        }
        let steps = routine.steps.count
        return "\(steps) step\(steps == 1 ? "" : "s"), done \(routine.manualCompletions) time\(routine.manualCompletions == 1 ? "" : "s")"
    }
}

/// The wide run layout: the routine's steps rise in on a tinted column, Butler's part on the right.
struct GlassRoutineRun: View {
    @ObservedObject var runner: RoutineRunner
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var routine: Routine? {
        switch runner.phase {
        case .idle: nil
        case let .confirmScope(routine, _), let .confirmEventControl(routine), let .running(routine, _),
             let .finished(routine, _), let .failed(routine, _): routine
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            if let routine {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        EnsoMark(presence: isRunning ? .noticed : .offering, size: 16)
                        Text(routine.name).font(Glass.heading).foregroundStyle(Glass.ink).lineLimit(2)
                    }
                    ForEach(Array(routine.steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(index + 1)").font(Glass.micro).foregroundStyle(Glass.onEnso)
                                .frame(width: 16, height: 16).background(Circle().fill(Glass.enso))
                            Text(step.summary).font(Glass.body).foregroundStyle(Glass.ink).lineLimit(3)
                        }
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 6)))
                    }
                    Spacer(minLength: 0)
                }
                .padding(16)
                .frame(width: 250, alignment: .topLeading)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(Glass.ensoTint.opacity(0.6))
                Rectangle().fill(Glass.line).frame(width: 1)
            }
            ScrollView {
                RoutineRunView(runner: runner).padding(16).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .overlay(alignment: .top) { Rectangle().fill(Glass.line).frame(height: 1) }
    }

    private var isRunning: Bool {
        if case .running = runner.phase { return true }
        return false
    }
}
