import ButlerCore
import SwiftUI

/// Stages in plan order with icon-and-text status and "Waiting on" (guided-goals G6.4.2).
struct GoalStageList: View {
    @ObservedObject var goals: GoalsViewModel
    let workspace: GoalWorkspace
    @State private var expanded: String?

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
            Text("STAGES").font(ButlerStyle.caption.weight(.semibold)).foregroundStyle(ButlerStyle.textSecondary).tracking(1)
                .accessibilityAddTraits(.isHeader)
            ForEach(workspace.goal.plan?.included ?? [], id: \.self) { stageID in
                if let stage = workspace.blueprint.stage(stageID), let state = workspace.displayState(stageID) {
                    ButlerCard {
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
                            header(stage, state)
                            if expanded == stageID { StageWork(goals: goals, workspace: workspace, stage: stage, state: state) }
                        }
                    }
                }
            }
        }
    }

    private func header(_ stage: GoalBlueprint.Stage, _ state: StageDisplayState) -> some View {
        let status = GoalPresentation.status(state)
        let waiting = GoalProgress.waitingOn(stage.id, in: workspace.goal, blueprint: workspace.blueprint)
            .compactMap { workspace.blueprint.stage($0)?.name }
        return Button {
            expanded = expanded == stage.id ? nil : stage.id
        } label: {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                    Text(stage.name).font(ButlerStyle.title)
                    Text(waiting.isEmpty ? stage.summary : "Waiting on: " + waiting.joined(separator: ", "))
                        .font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                ButlerStatusPill(title: status.title, systemName: status.systemName, tone: status.tone)
                Image(systemName: expanded == stage.id ? "chevron.up" : "chevron.down")
                    .foregroundStyle(ButlerStyle.textSecondary).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(stage.name), \(status.title)"
                            + (waiting.isEmpty ? "" : ", waiting on " + waiting.joined(separator: ", ")))
        .accessibilityValue(expanded == stage.id ? "Expanded" : "Collapsed")
        .accessibilityHint(expanded == stage.id ? "Collapse" : "Show tasks and documents")
    }
}

/// What the user can do in one stage right now.
private struct StageWork: View {
    @ObservedObject var goals: GoalsViewModel
    let workspace: GoalWorkspace
    let stage: GoalBlueprint.Stage
    let state: StageDisplayState
    @State private var acknowledged = false
    @State private var confirmingReopen = false

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
            if state == .inProgress {
                ForEach(stage.tasks) { task in taskRow(task) }
            }
            ForEach(stage.outputs, id: \.self) { docID in
                if let spec = workspace.blueprint.document(docID) {
                    DocumentEditor(goals: goals, spec: spec, document: workspace.documents[docID],
                                   editable: state == .inProgress || state == .awaitingReview)
                }
            }
            if state == .awaitingReview { reviewControls }
            actions
        }
        .confirmationDialog("Reopen \(stage.name)?", isPresented: $confirmingReopen, titleVisibility: .visible) {
            Button("Reopen") { Task { await goals.send(.reopenStage(stage.id)) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(DocumentImpact.preview(of: .stage(stage.id), plan: workspace.goal.plan, blueprint: workspace.blueprint)
                 ?? "Nothing downstream depends on this stage.")
        }
    }

    private func taskRow(_ task: GoalBlueprint.TaskSpec) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                Text(task.name).font(ButlerStyle.body)
                Text(GoalPresentation.capability(task.capability)).font(ButlerStyle.caption)
                    .foregroundStyle(ButlerStyle.textSecondary)
            }
            Spacer()
            if task.capability != .userInput, task.capability != .questionnaire {
                if goals.runningTaskID == task.id {
                    Button("Stop") { goals.cancelRun() }.butlerButton(.secondary)
                        .accessibilityLabel("Stop drafting \(task.name)")
                }
                ButlerAsyncButton(title: goals.runningTaskID == task.id ? "Working…" : "Draft", systemName: "wand.and.stars") {
                    await goals.run(stageID: stage.id, taskID: task.id)
                }
                .disabled(goals.runningTaskID != nil && goals.runningTaskID != task.id)
            }
        }
    }

    @ViewBuilder private var reviewControls: some View {
        let issues = workspace.approvalIssues(stage.id)
        ForEach(issues, id: \.self) { issue in
            Label(GoalPresentation.issue(issue, blueprint: workspace.blueprint),
                  systemImage: issue.isBlocking ? "exclamationmark.circle" : "info.circle")
                .font(ButlerStyle.caption)
                .foregroundStyle(issue.isBlocking ? ButlerStyle.warning : ButlerStyle.textSecondary)
        }
        if stage.needsProfessionalReview {
            Toggle(isOn: $acknowledged) {
                Text("I'll have a qualified professional check this (\((stage.professionalReview ?? []).map(\.rawValue).joined(separator: ", "))).")
                    .font(ButlerStyle.caption)
            }
            .toggleStyle(.checkbox)
        }
    }

    @ViewBuilder private var actions: some View {
        HStack {
            Spacer()
            switch state {
            case .ready:
                ButlerAsyncButton(title: "Start stage", systemName: "play", variant: .primary) {
                    await goals.send(.startStage(stage.id))
                }
            case .inProgress:
                ButlerAsyncButton(title: "Ready for review", systemName: "hand.raised", variant: .primary) {
                    let generation = workspace.goal.stages[stage.id]?.startedAtGeneration ?? -1
                    await goals.send(.submitForReview(stage.id, generation: generation))
                }
            case .awaitingReview:
                ButlerAsyncButton(title: "Request changes", systemName: "arrow.uturn.backward") {
                    await goals.send(.requestChanges(stage.id))
                }
                ButlerAsyncButton(title: "Approve stage", systemName: "checkmark", variant: .primary) {
                    await goals.send(.approveStage(stage.id, acknowledgedProfessionalReview: acknowledged))
                }
            case .approved, .stale:
                Button(state == .stale ? "Revisit" : "Reopen") { confirmingReopen = true }.butlerButton(.secondary)
            case .blocked, .skipped:
                EmptyView()
            }
        }
    }
}
