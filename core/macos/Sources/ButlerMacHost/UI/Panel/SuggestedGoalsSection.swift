import ButlerCore
import SwiftUI

/// Guided goals (P6): proposals wait for Approve/Decline; approved goals list their steps in plan
/// order, and only the person ticks a step done (a step waits until its dependencies are done).
struct SuggestedGoalsSection: View {
    @ObservedObject var center: SuggestedGoalCenter

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
            if center.planning {
                Label(ButlerCopy.goalPlanning, systemImage: "hourglass")
                    .font(ButlerStyle.caption)
                    .foregroundStyle(ButlerStyle.textSecondary)
            }
            ForEach(center.proposals) { proposal in
                ProposalCard(proposal: proposal, center: center)
            }
            if !center.goals.isEmpty {
                Text(ButlerCopy.goalHeading).font(ButlerStyle.caption.weight(.semibold))
                    .foregroundStyle(ButlerStyle.textSecondary)
                ForEach(center.goals) { goal in
                    GoalCard(goal: goal, center: center)
                }
            }
        }
    }
}

private struct ProposalCard: View {
    let proposal: SuggestedGoalCenter.Proposal
    @ObservedObject var center: SuggestedGoalCenter

    var body: some View {
        ButlerCard {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s2) {
                Text(ButlerCopy.goalProposalHeading).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                Text(proposal.blueprint.title).font(ButlerStyle.title)
                Text(proposal.blueprint.objective).font(ButlerStyle.body).fixedSize(horizontal: false, vertical: true)
                ForEach(Array(proposal.blueprint.steps.enumerated()), id: \.element.id) { index, step in
                    Text("\(index + 1). \(step.title)").font(ButlerStyle.body)
                }
                Text(ButlerCopy.goalProposalNote).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                HStack {
                    ButlerAsyncButton(title: ButlerCopy.goalApprove, systemName: "checkmark", variant: .primary) {
                        await center.approve(proposal.id)
                    }
                    ButlerAsyncButton(title: ButlerCopy.goalDecline, systemName: "xmark", variant: .ghost) {
                        await center.decline(proposal.id)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(ButlerCopy.goalProposalHeading): \(proposal.blueprint.title)")
    }
}

private struct GoalCard: View {
    let goal: SuggestedGoalRecord
    @ObservedObject var center: SuggestedGoalCenter

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
            HStack {
                Text(goal.title).font(ButlerStyle.body.weight(.semibold))
                if goal.isComplete {
                    ButlerStatusPill(title: ButlerCopy.goalComplete, systemName: "checkmark.circle", tone: .success)
                }
                Spacer()
                ButlerIconButton(systemName: "trash", label: ButlerCopy.goalDelete) {
                    Task { await center.delete(goalID: goal.id) }
                }
            }
            ForEach(goal.steps) { step in
                Toggle(isOn: Binding(
                    get: { step.status == .completed },
                    set: { done in Task { await center.setStep(goalID: goal.id, stepID: step.id, done: done) } }
                )) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(step.title).font(ButlerStyle.body)
                        if step.status != .completed && !goal.isReady(step) {
                            Text(ButlerCopy.goalStepWaiting).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                        } else if step.kind == .assisted {
                            Text(ButlerCopy.goalStepAssisted).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                        }
                    }
                }
                .toggleStyle(.checkbox)
                .disabled(step.status != .completed && !goal.isReady(step))
            }
        }
    }
}
