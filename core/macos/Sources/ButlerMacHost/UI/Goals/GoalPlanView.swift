import ButlerCore
import SwiftUI

/// The proposed plan: what is in, what is out and why, and the explicit approval (G3.2, G6.3).
struct GoalPlanView: View {
    @ObservedObject var goals: GoalsViewModel
    let workspace: GoalWorkspace

    var body: some View {
        let plan = workspace.goal.plan ?? GoalPlan(included: [], excluded: [:])
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s4) {
            ButlerSectionHeader(title: "A plan you can inspect.",
                                subtitle: "Remove stages nothing else depends on. Nothing starts until you approve.")
            ButlerCard {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(workspace.blueprint.stages) { stage in
                        row(stage, plan: plan)
                        if stage.id != workspace.blueprint.stages.last?.id { Divider().overlay(ButlerStyle.line) }
                    }
                }
            }
            HStack {
                Text("Change an answer below and the plan updates before you approve it.")
                    .font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                Spacer()
                ButlerAsyncButton(title: "Approve plan", systemName: "checkmark", variant: .primary) {
                    await goals.send(.approvePlan)
                }
                .accessibilityHint("Approves the plan. Nothing runs until you start a stage.")
            }
        }
    }

    private func row(_ stage: GoalBlueprint.Stage, plan: GoalPlan) -> some View {
        let included = plan.included.contains(stage.id)
        let exclusion = plan.excluded[stage.id]
        return HStack(alignment: .top, spacing: DesignTokens.Spacing.s3) {
            Image(systemName: included ? "checkmark.circle" : "minus.circle")
                .foregroundStyle(included ? ButlerStyle.accent : ButlerStyle.textSecondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                Text(stage.name).font(ButlerStyle.title)
                    .foregroundStyle(included ? ButlerStyle.textPrimary : ButlerStyle.textSecondary)
                Text(stage.summary).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if exclusion == .conditionNotMet {
                    Text("Not needed for your answers.").font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                }
                if stage.needsProfessionalReview {
                    Label("Needs a qualified professional's review", systemImage: "person.badge.shield.checkmark")
                        .font(ButlerStyle.caption).foregroundStyle(ButlerStyle.warning)
                }
            }
            Spacer()
            if included, GoalPlanner.isRemovable(stage.id, plan: plan, blueprint: workspace.blueprint) {
                Button("Remove") { Task { await goals.send(.removeStage(stage.id)) } }.butlerButton(.ghost)
                    .accessibilityLabel("Remove \(stage.name) from the plan")
            } else if exclusion == .removedByUser {
                Button("Restore") { Task { await goals.send(.restoreStage(stage.id)) } }.butlerButton(.secondary)
                    .accessibilityLabel("Restore \(stage.name) to the plan")
            }
        }
        .padding(.vertical, DesignTokens.Spacing.s3)
        .accessibilityElement(children: .combine)
    }
}
