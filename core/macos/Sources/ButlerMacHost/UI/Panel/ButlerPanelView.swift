import ButlerCore
import ButlerIntelligenceHost
import SwiftUI

/// Compact, command-first Butler panel. Context and secondary information are progressively
/// disclosed so the idle surface stays focused on one instruction and one next action.
struct ButlerPanelView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case butler = "Butler", ask = "Ask", routines = "Routines", settings = "Settings"
        var id: String { rawValue }
    }

    @ObservedObject var model: ButlerPanelModel
    @ObservedObject var assist: SelectionAssistController
    @ObservedObject var settings: PanelSettingsModel
    @ObservedObject var tracker: FrontmostAppTracker
    let compact: Bool
    let initialTab: Tab
    @ObservedObject var library: RoutineLibrary
    @ObservedObject var runner: RoutineRunner
    @ObservedObject var conversation: ConversationViewModel
    @ObservedObject var runtime: IntelligenceRuntimeController
    @ObservedObject var goals: SuggestedGoalCenter
    @ObservedObject var lessons: LessonCenter
    let onPlacement: (PanelPlacement) -> Void
    let onClose: () -> Void

    @State private var tab: Tab = .butler
    @FocusState private var fieldFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(ButlerStyle.line)
            content
                .padding(DesignTokens.Spacing.s4)
                .frame(maxWidth: .infinity, alignment: .leading)
            Divider().overlay(ButlerStyle.line)
            footer
        }
        .frame(minWidth: DesignTokens.Size.panelWidth, maxWidth: DesignTokens.Size.panelMaxWidth, alignment: .topLeading)
        .background(ButlerSurface(cornerRadius: DesignTokens.Radius.lg))
        .onAppear {
            tab = initialTab
            fieldFocused = initialTab == .butler
        }
        .onChange(of: tab) { _, next in
            if next == .butler { fieldFocused = true }
        }
    }

    private var header: some View {
        VStack(spacing: DesignTokens.Spacing.s3) {
            HStack(spacing: DesignTokens.Spacing.s2) {
                EnsoGlyph(size: 16)
                Text("Butler").font(ButlerStyle.title)
                ButlerStatusPill(
                    title: settings.paused ? "Paused" : assist.privacy.title,
                    systemName: settings.paused ? "pause" : "lock",
                    tone: settings.paused ? .warning : .active
                )
                Spacer()
                ButlerIconButton(systemName: "xmark", label: "Close Butler (Escape)", action: onClose)
            }

            HStack(spacing: DesignTokens.Spacing.s1) {
                ForEach(Tab.allCases) { item in
                    PanelTabButton(title: item.rawValue, isSelected: tab == item) {
                        withAnimation(reduceMotion ? nil : ButlerStyle.animation(DesignTokens.Motion.fast)) {
                            tab = item
                        }
                    }
                }
                Spacer()
                if library.chromeDrafts.count + library.routines.count > 0, tab == .routines {
                    Text("\(library.chromeDrafts.count + library.routines.count)")
                        .font(ButlerStyle.caption.monospacedDigit())
                        .foregroundStyle(ButlerStyle.textSecondary)
                }
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.s3)
        .padding(.top, DesignTokens.Spacing.s3)
        .padding(.bottom, DesignTokens.Spacing.s2)
    }

    @ViewBuilder private var content: some View {
        switch tab {
        case .butler:
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s4) {
                if !compact {
                    contextCard
                }
                commandField
                results
                if !compact, !assist.history.isEmpty {
                    history
                }
            }
            .transition(.opacity)
        case .ask:
            ConversationView(model: conversation, runtime: runtime, goals: goals, lessons: lessons)
                .transition(.opacity)
        case .routines:
            RoutinesView(library: library, runner: runner)
                .transition(.opacity.combined(with: .move(edge: .trailing)))
        case .settings:
            ButlerCard {
                PanelSettingsView(
                    settings: settings,
                    policy: assist.policy,
                    placement: PanelPlacement.stored(),
                    onPlacement: onPlacement
                )
            }
            .transition(.opacity.combined(with: .move(edge: .trailing)))
        }
    }

    private var contextCard: some View {
        ButlerCard {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
                HStack(spacing: DesignTokens.Spacing.s3) {
                    Image(systemName: "app.dashed")
                        .font(ButlerStyle.heading)
                        .foregroundStyle(ButlerStyle.accent)
                        .frame(width: DesignTokens.Size.controlHeight, height: DesignTokens.Size.controlHeight)
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                        Text(tracker.name.isEmpty ? "No active app" : tracker.name)
                            .font(ButlerStyle.title)
                        Text(contextDescription)
                            .font(ButlerStyle.caption)
                            .foregroundStyle(ButlerStyle.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if let bundleID = tracker.bundleID {
                        Toggle("Butler enabled for \(tracker.name)", isOn: Binding(
                            get: { assist.policy.isEnabled(bundleID: bundleID) },
                            set: { assist.policy.setEnabled($0, bundleID: bundleID) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .disabled(SensitivityClassifier().isDeniedApp(bundleID))
                    }
                }
                Divider().overlay(ButlerStyle.line)
                WhatButlerSeesView(assist: assist, policy: assist.policy, tracker: tracker, settings: settings)
            }
        }
    }

    private var contextDescription: String {
        if settings.paused { return "Observation and suggestions are paused." }
        if !assist.permission.isTrusted { return "Manual instructions are available; selection access is off." }
        switch assist.state {
        case .dormant: return "Ready when you select text or give an instruction."
        case .aware, .offering, .working: return "Current selection only · \(assist.privacy.title)"
        }
    }

    private var commandField: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
            HStack(spacing: DesignTokens.Spacing.s3) {
                Image(systemName: "sparkles")
                    .foregroundStyle(ButlerStyle.accent)
                    .accessibilityHidden(true)
                TextField(ButlerCopy.palettePlaceholder, text: $model.instruction)
                    .textFieldStyle(.plain)
                    .font(ButlerStyle.body)
                    .focused($fieldFocused)
                    .onSubmit { model.submit() }
                    .accessibilityLabel(ButlerCopy.palettePlaceholder)
                if !model.instruction.isEmpty {
                    Button {
                        model.submit()
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(ButlerStyle.label)
                            .frame(width: DesignTokens.Size.minTarget, height: DesignTokens.Size.minTarget)
                    }
                    .butlerButton(.primary)
                    .accessibilityLabel("Interpret instruction")
                    .help("Interpret instruction (Return)")
                }
            }
            .padding(.horizontal, DesignTokens.Spacing.s3)
            .padding(.vertical, DesignTokens.Spacing.s2)
            .background(ButlerStyle.raised)
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.lg, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.lg, style: .continuous)
                    .strokeBorder(fieldFocused ? ButlerStyle.accent : ButlerStyle.line, lineWidth: fieldFocused ? 1.5 : 1)
            )
            .animation(reduceMotion ? nil : ButlerStyle.animation(DesignTokens.Motion.fast), value: fieldFocused)

            if case .idle = model.phase, model.instruction.isEmpty {
                HStack(spacing: DesignTokens.Spacing.s2) {
                    QuickCommand(title: "Explain", systemName: "text.book.closed") {
                        model.instruction = "Explain this selection"
                    }
                    QuickCommand(title: "Improve", systemName: "wand.and.stars") {
                        model.instruction = "Improve this selection"
                    }
                    QuickCommand(title: "Extract", systemName: "checklist") {
                        model.instruction = "Extract action items"
                    }
                }
            }

            if case .idle = model.phase, model.instruction.isEmpty,
               PanelGoalCue.isVisible(cue: settings.goalCue, panelIdle: true,
                                      selectionAssistActive: assist.state != .dormant, paused: settings.paused),
               let cue = settings.goalCue {
                Button(action: settings.onOpenGoal) {
                    Label(cue, systemImage: "flag")
                        .font(ButlerStyle.caption)
                        .foregroundStyle(ButlerStyle.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: DesignTokens.Size.minTarget, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open this goal in the Studio")
                .accessibilityLabel(cue)
                .accessibilityHint("Opens the goal's decisions in Butler Studio")
            }

            if case let .planned(plan) = model.phase {
                PlanView(plan: plan, onConfirm: model.confirm, onCancel: model.reset)
            }
        }
    }

    @ViewBuilder private var results: some View {
        switch model.phase {
        case .idle, .planned:
            EmptyView()
        case let .running(step):
            PanelMessage(tone: .active, systemName: "ellipsis.circle") {
                HStack(spacing: DesignTokens.Spacing.s2) {
                    ProgressView().controlSize(.small)
                    Text(step).font(ButlerStyle.body)
                }
            }
        case let .done(output, summary):
            ButlerCard {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
                    Label(summary, systemImage: "checkmark.circle.fill")
                        .font(ButlerStyle.label)
                        .foregroundStyle(ButlerStyle.success)
                    if !output.isEmpty {
                        ScrollView {
                            Text(output)
                                .font(ButlerStyle.body)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 220)
                    }
                    HStack {
                        if !assist.history.isEmpty, compact {
                            Button(ButlerCopy.actionUndo) { assist.undo() }.butlerButton(.ghost)
                        }
                        Spacer()
                        if let plan = model.completedPlan {
                            Button(ButlerCopy.routineSaveAs) { saveRoutine(from: plan) }
                                .butlerButton(.secondary)
                        }
                    }
                }
            }
        case let .needsInput(question):
            PanelMessage(tone: .warning, systemName: "questionmark.circle") {
                Text(question)
                    .font(ButlerStyle.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case let .failed(reason):
            ButlerCard {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
                    Label("Couldn’t complete that", systemImage: "exclamationmark.circle")
                        .font(ButlerStyle.label)
                        .foregroundStyle(ButlerStyle.danger)
                    Text(reason)
                        .font(ButlerStyle.body)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(ButlerCopy.actionRetry) { model.submit() }.butlerButton(.secondary)
                }
            }
        }
    }

    private var history: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s2) {
                ForEach(Array(assist.history.enumerated()), id: \.offset) { _, change in
                    Label(
                        ButlerCopy.panelReplaced(text: String(change.originalText.prefix(40))),
                        systemImage: "arrow.uturn.backward"
                    )
                    .font(ButlerStyle.caption)
                    .lineLimit(1)
                }
                HStack {
                    Button(ButlerCopy.actionUndo) { assist.undo() }.butlerButton(.secondary)
                    Button(ButlerCopy.seeForget) { assist.forgetSession() }.butlerButton(.ghost)
                }
            }
            .padding(.top, DesignTokens.Spacing.s2)
        } label: {
            Text("\(ButlerCopy.panelSession) · \(assist.history.count)")
                .font(ButlerStyle.label)
        }
    }

    private var footer: some View {
        HStack(spacing: DesignTokens.Spacing.s2) {
            Image(systemName: "app")
                .font(ButlerStyle.caption)
                .foregroundStyle(ButlerStyle.textSecondary)
                .accessibilityHidden(true)
            Text(tracker.name.isEmpty ? "Ready" : tracker.name)
                .font(ButlerStyle.caption)
                .foregroundStyle(ButlerStyle.textSecondary)
                .lineLimit(1)
            Spacer()
            if tab == .butler {
                ButlerKeyHint(key: "↵")
                Text("Continue")
                    .font(ButlerStyle.caption)
                    .foregroundStyle(ButlerStyle.textSecondary)
                ButlerKeyHint(key: "esc")
            } else {
                Text("Local session")
                    .font(ButlerStyle.caption)
                    .foregroundStyle(ButlerStyle.textSecondary)
            }
            ButlerIconButton(systemName: "arrow.up.right.square", label: "Open workflow studio") {
                settings.onOpenConsole()
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.s3)
        .frame(minHeight: DesignTokens.Size.controlHeight + DesignTokens.Spacing.s2)
    }
}

extension ButlerPanelView {
    /// The palette run just completed by hand counts as the first manual completion.
    func saveRoutine(from plan: PalettePlan) {
        let app = tracker.bundleID.map { (bundleID: $0, name: tracker.name) }
        let name = model.instruction.trimmingCharacters(in: .whitespaces).prefix(40)
        let routine = RoutinePolicy.fromCompletedPlan(
            plan, name: name.isEmpty ? "Routine" : String(name), app: app,
            nowMs: Int64(Date().timeIntervalSince1970 * 1000)
        )
        Task {
            await library.save(routine)
            tab = .routines
        }
    }
}

/// Interpreted plan, affected scope and confirmation (docs/butler-uiux.md "Command-first").
private struct PlanView: View {
    let plan: PalettePlan
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        ButlerCard {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
                Label(ButlerCopy.palettePlanTitle, systemImage: "point.3.connected.trianglepath.dotted")
                    .font(ButlerStyle.label)
                    .foregroundStyle(ButlerStyle.accent)
                ForEach(Array(plan.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: DesignTokens.Spacing.s2) {
                        Text("\(index + 1).")
                            .font(ButlerStyle.mono)
                            .foregroundStyle(ButlerStyle.textSecondary)
                        Text(step.summary).font(ButlerStyle.body)
                    }
                }
                Label(ButlerCopy.paletteScope(scope: plan.scope), systemImage: "scope")
                    .font(ButlerStyle.caption)
                    .foregroundStyle(ButlerStyle.textSecondary)
                Divider().overlay(ButlerStyle.line)
                HStack {
                    Text(ButlerCopy.paletteConfirm).font(ButlerStyle.body)
                    Spacer()
                    Button(ButlerCopy.actionCancel, action: onCancel)
                        .butlerButton(.ghost)
                        .keyboardShortcut(.cancelAction)
                    Button(ButlerCopy.actionContinue, action: onConfirm)
                        .butlerButton(.primary)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

private struct PanelTabButton: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(ButlerStyle.label)
                .foregroundStyle(isSelected ? ButlerStyle.textPrimary : ButlerStyle.textSecondary)
                .padding(.horizontal, DesignTokens.Spacing.s3)
                .frame(minHeight: DesignTokens.Size.minTarget)
                .background(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous)
                        .fill(isSelected ? ButlerStyle.accent.opacity(0.1) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct QuickCommand: View {
    let title: String
    let systemName: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemName)
        }
        .butlerButton(.secondary)
        .help("\(title) the current selection")
    }
}

private struct PanelMessage<Content: View>: View {
    let tone: ButlerStatusTone
    let systemName: String
    let content: Content

    init(tone: ButlerStatusTone, systemName: String, @ViewBuilder content: () -> Content) {
        self.tone = tone
        self.systemName = systemName
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.s2) {
            Image(systemName: systemName).foregroundStyle(tone.color)
            content
        }
        .padding(DesignTokens.Spacing.s3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tone.color.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous))
    }
}
