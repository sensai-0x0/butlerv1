import ButlerCore
import SwiftUI

/// One goal (guided-goals G6.4): decisions waiting first, then the phase's content.
struct GoalDetailView: View {
    @ObservedObject var goals: GoalsViewModel
    @State private var confirmingDelete = false

    var body: some View {
        if let ws = goals.workspace {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s5) {
                header(ws)
                messages
                DecisionsCard(workspace: ws)
                switch ws.goal.phase {
                case .discovery: GoalDiscoveryView(goals: goals, workspace: ws)
                case .planProposed:
                    GoalPlanView(goals: goals, workspace: ws)
                    AssumptionsRegister(goals: goals, workspace: ws)
                case .active, .completed:
                    GoalStageList(goals: goals, workspace: ws)
                    GoalDocumentsView(goals: goals, workspace: ws)
                    AssumptionsRegister(goals: goals, workspace: ws)
                }
                links(ws.blueprint)
            }
            .confirmationDialog("Delete this goal?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Delete goal and documents", role: .destructive) {
                    Task { await goals.delete(goalID: ws.goal.id) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This removes the goal, its answers, and every document version from this Mac. Exported files are kept.")
            }
        }
    }

    private func header(_ ws: GoalWorkspace) -> some View {
        let phase = GoalPresentation.phase(ws.goal.phase)
        return HStack(alignment: .top) {
            Button { goals.close() } label: { Label("Goals", systemImage: "chevron.left") }
                .butlerButton(.ghost).keyboardShortcut(.cancelAction)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                Text(ws.goal.title).font(ButlerStyle.heading)
                Text(ws.blueprint.name).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
            }
            Spacer()
            ButlerStatusPill(title: phase.title, systemName: phase.systemName, tone: phase.tone)
            ButlerIconButton(systemName: "trash", label: "Delete this goal") { confirmingDelete = true }
        }
    }

    @ViewBuilder private var messages: some View {
        if let error = goals.errorMessage {
            Label(error, systemImage: "exclamationmark.triangle")
                .font(ButlerStyle.body).foregroundStyle(ButlerStyle.warning)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.updatesFrequently)
        }
        if let info = goals.infoMessage {
            Label(info, systemImage: "checkmark.circle").font(ButlerStyle.body).foregroundStyle(ButlerStyle.success)
        }
        ForEach(goals.notes, id: \.self) { note in
            Label(note, systemImage: "info.circle").font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
        }
    }

    @ViewBuilder private func links(_ blueprint: GoalBlueprint) -> some View {
        if let links = blueprint.links, !links.isEmpty {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s2) {
                Text("Official resources (Butler doesn't fetch these)").font(ButlerStyle.caption)
                    .foregroundStyle(ButlerStyle.textSecondary)
                ForEach(links, id: \.url) { link in
                    if let url = URL(string: link.url) { Link(link.title, destination: url).font(ButlerStyle.caption) }
                }
            }
        }
    }
}

/// Everything only the user can do next, most blocking first.
struct DecisionsCard: View {
    let workspace: GoalWorkspace

    var body: some View {
        let decisions = workspace.decisions
        if !decisions.isEmpty {
            ButlerCard {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.s2) {
                    Label("Decisions waiting · \(decisions.count)", systemImage: "hand.raised")
                        .font(ButlerStyle.title).foregroundStyle(ButlerStyle.warning)
                    ForEach(decisions, id: \.self) { decision in
                        Text("• " + GoalPresentation.decision(decision, blueprint: workspace.blueprint))
                            .font(ButlerStyle.body)
                    }
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}
