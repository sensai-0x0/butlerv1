import ButlerCore
import SwiftUI

/// What the Now view leads with: one offer at a time, or a quiet line that says why there is none.
enum GlassCue: Equatable {
    case candidate(id: String, title: String, reason: String)
    case routine(id: String, title: String, reason: String)
    case goal(id: String, text: String)
    case quiet(String)

    var key: String {
        switch self {
        case let .candidate(id, _, _): "c-\(id)"
        case let .routine(id, _, _): "r-\(id)"
        case let .goal(id, _): "g-\(id)"
        case let .quiet(text): "q-\(text)"
        }
    }

    /// Priority from the architecture guide: a paused Butler offers nothing; a live candidate
    /// beats a routine, which beats the lowest-priority goal cue.
    static func resolve(paused: Bool, candidate: Candidate?, routine: Routine?,
                        goal: (goalID: String, text: String)?) -> GlassCue {
        if paused { return .quiet("Butler is paused. Resume when you want suggestions again.") }
        if let candidate {
            return .candidate(id: candidate.id, title: "Open \(candidate.targetSummary)",
                              reason: candidate.evidence.reason)
        }
        if let routine {
            let steps = routine.steps.count
            return .routine(id: routine.id, title: "Run \(routine.name)",
                            reason: "\(steps) step\(steps == 1 ? "" : "s"), done \(routine.manualCompletions) time\(routine.manualCompletions == 1 ? "" : "s") by you. Butler asks before anything changes.")
        }
        if let goal { return .goal(id: goal.goalID, text: goal.text) }
        return .quiet("Nothing to offer yet. Butler suggests a next step when it notices one.")
    }
}

/// The resting view: the offer (or quiet), a way to ask, the four places to go, and learning.
struct GlassNowView: View {
    let services: GlassServices
    @ObservedObject var state: GlassPanelState
    @ObservedObject var console: ButlerConsoleViewModel
    @ObservedObject var library: RoutineLibrary
    @ObservedObject var goals: GoalsViewModel
    @ObservedObject var settings: PanelSettingsModel
    @ObservedObject var panel: ButlerPanelModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var askFocused: Bool

    init(services: GlassServices) {
        self.services = services
        state = services.state
        console = services.console
        library = services.library
        goals = services.console.goals
        settings = services.settings
        panel = services.panel
    }

    private var cue: GlassCue {
        GlassCue.resolve(paused: settings.paused, candidate: console.activeCandidate,
                         routine: services.routineSuggestion(), goal: goals.nextDecisionCue)
    }

    var body: some View {
        VStack(spacing: 0) {
            content
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { geo in
                    Color.clear
                        .onAppear { state.setFitHeight(geo.size.height) }
                        .onChange(of: geo.size.height) { _, height in state.setFitHeight(height) }
                })
            Spacer(minLength: 0)
        }
        .frame(maxWidth: state.focus ? 600 : .infinity, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(Glass.move(reduceMotion), value: cue.key)
    }

    /// Everything Now shows, at its natural height; the glass is sized to fit it.
    private var content: some View {
        VStack(spacing: 0) {
            cueView
                .id(cue.key)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            if case .quiet = cue {
                GlassHairline()
            }
            askRow.padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 4)
            // In Focus the sidebar already lists these places.
            if !state.focus { places }
            GlassHairline().padding(.top, 6)
            GlassToggleRow(title: "Learn my usual next file", detail: "Stays on this Mac",
                           isOn: learningBinding(console: console, state: state))
        }
    }

    private var places: some View {
            VStack(spacing: 1) {
                GlassNavRow(title: "Routines", count: count(library.routines.count), systemImage: "arrow.triangle.branch") {
                    state.go(.routines)
                }
                GlassNavRow(title: "Goals", count: goalCount, systemImage: "flag") { state.go(.goals) }
                GlassNavRow(title: "From Chrome", count: count(library.chromeDrafts.count), systemImage: "globe") {
                    state.go(.chrome)
                }
                GlassNavRow(title: "Privacy & sites", systemImage: "hand.raised") { state.go(.privacy) }
            }
            .padding(.horizontal, 6)
    }

    private var goalCount: String? {
        guard goals.enabled else { return nil }
        return goals.decisionCount > 0 ? "\(goals.decisionCount) waiting" : count(goals.goals.count)
    }

    private func count(_ value: Int) -> String? { value > 0 ? "\(value)" : nil }

    @ViewBuilder private var cueView: some View {
        switch cue {
        case let .candidate(_, title, reason):
            offer(title: title, reason: reason, why: true, primary: "Open", secondary: "Not now",
                  onPrimary: services.onAcceptCandidate, onSecondary: services.onDismissCandidate)
        case let .routine(id, title, reason):
            offer(title: title, reason: reason, why: false, primary: "Run", secondary: "Not now",
                  onPrimary: { runRoutine(id) }, onSecondary: { dismissRoutine(id) })
        case let .goal(id, text):
            offer(title: text, reason: "A goal is waiting for your decision.", why: false, primary: "Open goal",
                  secondary: nil, onPrimary: { openGoal(id) }, onSecondary: {})
        case let .quiet(text):
            HStack(alignment: .top, spacing: 10) {
                Text(text).font(Glass.body).foregroundStyle(Glass.ink2).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if settings.paused {
                    Button("Resume", action: services.onTogglePause).glassButton(.ghost)
                }
            }
            .padding(16)
        }
    }

    private func offer(title: String, reason: String, why: Bool, primary: String, secondary: String?,
                       onPrimary: @escaping () -> Void, onSecondary: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(Glass.offer).foregroundStyle(Glass.ink)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(reason).font(Glass.body).foregroundStyle(Glass.ink2).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                if why {
                    Button("Why?") { state.toggleInspector() }
                        .glassButton(.link)
                        .keyboardShortcut("y", modifiers: .command)
                        .help("Why this suggestion (⌘Y)")
                        .accessibilityHint("Shows the evidence behind this suggestion")
                        .accessibilityValue(state.inspector ? "Open" : "Closed")
                }
            }
            HStack(spacing: 6) {
                Button(primary, action: onPrimary).glassButton(.primary).keyboardShortcut(.defaultAction)
                if let secondary { Button(secondary, action: onSecondary).glassButton(.ghost) }
            }
            .padding(.top, 6)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Glass.ensoTint)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Suggestion: \(title)")
    }

    /// Type here and press Return: the panel slides to Ask and Butler works on it.
    private var askRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles").font(.system(size: 12)).foregroundStyle(Glass.enso)
                .accessibilityHidden(true)
            TextField("Ask Butler about what you’ve selected…", text: $panel.instruction)
                .textFieldStyle(.plain)
                .font(Glass.rowTitle)
                .focused($askFocused)
                .onSubmit(submitAsk)
            if !panel.instruction.isEmpty {
                Button(action: submitAsk) {
                    Image(systemName: "arrow.up").font(.system(size: 11, weight: .bold))
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Glass.enso))
                        .foregroundStyle(Glass.onEnso)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Ask")
                .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Glass.hover)
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(askFocused ? Glass.enso.opacity(0.7) : .clear, lineWidth: 1))
        )
        .animation(Glass.pop(reduceMotion), value: panel.instruction.isEmpty)
        .help("Ask Butler to explain, improve or extract from your selection. Return opens Ask.")
    }

    private func submitAsk() {
        guard !panel.instruction.trimmingCharacters(in: .whitespaces).isEmpty else {
            state.go(.ask)
            return
        }
        panel.submit()
        state.go(.ask)
    }

    private func runRoutine(_ id: String) {
        guard let routine = library.routines.first(where: { $0.id == id }) else { return }
        services.runner.start(routine)
        state.go(.routines)
    }

    private func dismissRoutine(_ id: String) {
        guard let routine = library.routines.first(where: { $0.id == id }) else { return }
        library.dismissSuggestion(routine)
        state.showToast("Okay. Not now for \(routine.name).")
    }

    private func openGoal(_ id: String) {
        state.go(.goals)
        Task { await goals.open(goalID: id) }
    }
}

/// Learning on is one tap. Learning off deletes what Butler learned, so it asks first.
@MainActor
func learningBinding(console: ButlerConsoleViewModel, state: GlassPanelState) -> Binding<Bool> {
    Binding(
        get: { console.learningEnabled },
        set: { next in
            if next {
                Task { await console.setLearningOptIn(true) }
                state.showToast("Learning on. It stays on this Mac.")
            } else {
                state.present(GlassSheet(
                    title: "Turn off learning?",
                    message: "Butler stops learning and deletes the habits it learned on this Mac. Built-in suggestions keep working.",
                    confirmTitle: "Turn off and forget", tone: .danger
                ) {
                    Task { await console.setLearningOptIn(false) }
                    state.showToast("Learning off. Learned habits deleted.")
                })
            }
        }
    )
}
