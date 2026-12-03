import ButlerCore
import SwiftUI

/// Ask has two modes behind one sliding switch: work on the selected text (plan, confirm, result),
/// or chat with Butler. Nothing that changes another app runs without Continue.
struct GlassAskView: View {
    let services: GlassServices
    @ObservedObject var state: GlassPanelState
    @ObservedObject var model: ButlerPanelModel
    @ObservedObject var assist: SelectionAssistController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var modeSpace
    @FocusState private var fieldFocused: Bool

    init(services: GlassServices) {
        self.services = services
        state = services.state
        model = services.panel
        assist = services.panel.assist
    }

    var body: some View {
        VStack(spacing: 0) {
            GlassViewHeader(backTitle: state.navigation.backTitle, title: nil, onBack: state.back,
                            trailing: AnyView(modePicker))
            Group {
                switch state.askMode {
                case .selection: selection.transition(slide(from: .leading))
                case .chat: chat.transition(slide(from: .trailing))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipped()
        }
        .animation(Glass.move(reduceMotion), value: state.askMode)
        .onAppear { fieldFocused = state.askMode == .selection }
    }

    private func slide(from edge: Edge) -> AnyTransition {
        reduceMotion ? .opacity : .move(edge: edge).combined(with: .opacity)
    }

    /// A two-way switch whose highlight slides between the choices.
    private var modePicker: some View {
        HStack(spacing: 0) {
            ForEach(GlassPanelState.AskMode.allCases, id: \.self) { mode in
                Button { state.setAskMode(mode) } label: {
                    Text(mode.title)
                        .font(Glass.button)
                        .foregroundStyle(state.askMode == mode ? Glass.ink : Glass.ink2)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background {
                            if state.askMode == mode {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(ButlerStyle.raised)
                                    .shadow(color: .black.opacity(0.08), radius: 1, y: 1)
                                    .matchedGeometryEffect(id: "mode", in: modeSpace)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(state.askMode == mode ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Glass.hover))
        .animation(Glass.pop(reduceMotion), value: state.askMode)
    }

    // MARK: Selection

    private var selection: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                field
                if case .idle = model.phase, model.instruction.isEmpty { quickCommands }
                if case let .planned(plan) = model.phase {
                    GlassPlanCard(plan: plan, onConfirm: model.confirm, onCancel: model.reset)
                }
                result
                if !assist.history.isEmpty { session }
            }
            .padding(16)
        }
    }

    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles").foregroundStyle(Glass.enso).accessibilityHidden(true)
            TextField(ButlerCopy.palettePlaceholder, text: $model.instruction, axis: .vertical)
                .textFieldStyle(.plain)
                .font(Glass.rowTitle)
                .lineLimit(1...4)
                .focused($fieldFocused)
                .onSubmit(model.submit)
            if !model.instruction.isEmpty {
                Button(action: model.submit) {
                    Image(systemName: "arrow.up").font(.system(size: 11, weight: .bold))
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Glass.enso))
                        .foregroundStyle(Glass.onEnso)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Interpret instruction")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Glass.hover)
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(fieldFocused ? Glass.enso.opacity(0.7) : .clear, lineWidth: 1))
        )
    }

    private var quickCommands: some View {
        HStack(spacing: 6) {
            chip("Explain", "text.book.closed", "Explain this selection")
            chip("Improve", "wand.and.stars", "Improve this selection")
            chip("Extract", "checklist", "Extract action items")
        }
    }

    private func chip(_ title: String, _ icon: String, _ instruction: String) -> some View {
        Button { model.instruction = instruction } label: {
            Label(title, systemImage: icon).font(Glass.button).foregroundStyle(Glass.ink)
                .padding(.horizontal, 10).frame(height: 26)
                .background(Capsule().strokeBorder(Glass.line, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("\(title) the current selection")
    }

    @ViewBuilder private var result: some View {
        switch model.phase {
        case .idle, .planned:
            EmptyView()
        case let .running(step):
            HStack(spacing: 8) {
                EnsoMark(presence: .noticed, size: 16)
                Text(step).font(Glass.body).foregroundStyle(Glass.ink2)
            }
        case let .done(output, summary):
            VStack(alignment: .leading, spacing: 10) {
                Label(summary, systemImage: "checkmark.circle.fill").font(Glass.button).foregroundStyle(Glass.enso)
                if !output.isEmpty {
                    Text(output).font(Glass.body).foregroundStyle(Glass.ink).lineSpacing(3)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Glass.hover))
                }
                if let plan = model.completedPlan {
                    Button(ButlerCopy.routineSaveAs) { saveRoutine(from: plan) }.glassButton(.ghost)
                }
            }
        case let .needsInput(question):
            Label(question, systemImage: "questionmark.circle").font(Glass.body).foregroundStyle(Glass.amber)
                .fixedSize(horizontal: false, vertical: true)
        case let .failed(reason):
            VStack(alignment: .leading, spacing: 8) {
                Text("Couldn’t complete that").font(Glass.heading).foregroundStyle(Glass.danger)
                Text(reason).font(Glass.body).foregroundStyle(Glass.ink2).fixedSize(horizontal: false, vertical: true)
                Button(ButlerCopy.actionRetry, action: model.submit).glassButton(.ghost)
            }
        }
    }

    private var session: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(ButlerCopy.panelSession) · \(assist.history.count)").font(Glass.status).foregroundStyle(Glass.ink2)
            HStack(spacing: 6) {
                Button(ButlerCopy.actionUndo) {
                    assist.undo()
                    state.showToast("Undid the last change")
                }
                .glassButton(.ghost)
                Button(ButlerCopy.seeForget) { assist.forgetSession() }.glassButton(.dangerText)
            }
        }
    }

    private func saveRoutine(from plan: PalettePlan) {
        let tracker = services.tracker
        let app = tracker.bundleID.map { (bundleID: $0, name: tracker.name) }
        let name = model.instruction.trimmingCharacters(in: .whitespaces).prefix(40)
        let routine = RoutinePolicy.fromCompletedPlan(
            plan, name: name.isEmpty ? "Routine" : String(name), app: app,
            nowMs: Int64(Date().timeIntervalSince1970 * 1000)
        )
        Task {
            await services.library.save(routine)
            state.showToast("Saved “\(routine.name)” in Routines")
        }
    }

    // MARK: Chat

    private var chat: some View {
        ScrollView {
            ConversationView(model: services.conversation, runtime: services.runtime,
                             goals: services.goalCenter, lessons: services.lessons)
                .padding(16)
        }
    }
}

/// What Butler will do, what it touches, and Continue. Return continues; Escape cancels.
struct GlassPlanCard: View {
    let plan: PalettePlan
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(ButlerCopy.palettePlanTitle).font(Glass.heading).foregroundStyle(Glass.ink)
            ForEach(Array(plan.steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(index + 1)").font(Glass.micro).foregroundStyle(Glass.onEnso)
                        .frame(width: 16, height: 16).background(Circle().fill(Glass.enso))
                    Text(step.summary).font(Glass.body).foregroundStyle(Glass.ink)
                }
            }
            Text(ButlerCopy.paletteScope(scope: plan.scope)).font(Glass.status).foregroundStyle(Glass.ink2)
            HStack(spacing: 6) {
                Spacer()
                Button(ButlerCopy.actionCancel, action: onCancel).glassButton(.ghost).keyboardShortcut(.cancelAction)
                Button(ButlerCopy.actionContinue, action: onConfirm).glassButton(.primary).keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Glass.ensoTint))
        .accessibilityElement(children: .contain)
    }
}
