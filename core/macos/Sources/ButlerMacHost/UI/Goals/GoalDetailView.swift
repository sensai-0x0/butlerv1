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
                notes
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
            .confirmationDialog("Discard unsaved changes?", isPresented: $goals.confirmingDiscard,
                                titleVisibility: .visible) {
                Button("Discard and go back", role: .destructive) { goals.close() }
                Button("Keep editing", role: .cancel) {}
            } message: {
                Text("You have typing that hasn't been saved. Going back loses it.")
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
            Button { goals.requestClose() } label: { Label("Goals", systemImage: "chevron.left") }
                .butlerButton(.ghost).keyboardShortcut(.cancelAction)
                .accessibilityLabel("Back to all goals")
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                Text(ws.goal.title).font(ButlerStyle.heading).accessibilityAddTraits(.isHeader)
                Text(ws.blueprint.name).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
            }
            Spacer()
            ButlerStatusPill(title: phase.title, systemName: phase.systemName, tone: phase.tone)
            ButlerIconButton(systemName: "trash", label: "Delete this goal") { confirmingDelete = true }
        }
    }

    /// Notes about the last draft (e.g. figures to check) stay with the goal. Errors and
    /// confirmations show in the pinned `GoalMessageBar`, so they're never scrolled out of view.
    @ViewBuilder private var notes: some View {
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
                        let text = GoalPresentation.decision(decision, blueprint: workspace.blueprint)
                        Text("• " + text).font(ButlerStyle.body).accessibilityLabel(text)
                    }
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}
