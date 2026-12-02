import ButlerCore
import SwiftUI

/// The Studio's Goals section (guided-goals G6.1): the goal list, or one goal's workspace.
struct GoalsSection: View {
    @ObservedObject var goals: GoalsViewModel

    var body: some View {
        Group {
            if !goals.enabled {
                ButlerEmptyState(systemName: "flag.slash", title: "Guided Goals is off",
                                 message: "Turn it on in Settings to plan goals with Butler. Your existing goals are kept.")
            } else if goals.workspace != nil {
                GoalDetailView(goals: goals)
            } else {
                list
            }
        }
        .task { await goals.refresh() }
        .sheet(item: $goals.pendingStart) { blueprint in
            StartGoalSheet(blueprint: blueprint) { title in
                goals.pendingStart = nil
                Task { await goals.start(blueprintID: blueprint.id, title: title) }
            } onCancel: { goals.pendingStart = nil }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s5) {
            ButlerSectionHeader(
                title: "From intention to outcome.",
                subtitle: "Pick a blueprint, answer a few questions, and approve a plan. Butler tracks every stage and document; you make every decision."
            )
            if goals.goals.isEmpty {
                ButlerEmptyState(systemName: "flag.checkered", title: "No goals yet",
                                 message: "Start from a blueprint below. Everything stays on this Mac.")
            } else {
                ButlerCard {
                    VStack(spacing: 0) {
                        ForEach(goals.goals) { goal in GoalRow(goal: goal, goals: goals) }
                    }
                }
            }
            BlueprintList(blueprints: goals.blueprints) { goals.requestStart(blueprintID: $0.id) }
        }
    }
}

private struct GoalRow: View {
    let goal: GoalInstance
    @ObservedObject var goals: GoalsViewModel

    var body: some View {
        let status = GoalPresentation.phase(goal.phase)
        let decisions = goals.blueprint(for: goal).map { GoalProgress.pendingDecisions(goal, blueprint: $0).count } ?? 0
        Button {
            Task { await goals.open(goalID: goal.id) }
        } label: {
            HStack(spacing: DesignTokens.Spacing.s3) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                    Text(goal.title).font(ButlerStyle.title)
                    Text(goals.blueprint(for: goal)?.name ?? "Blueprint unavailable")
                        .font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                }
                Spacer()
                if decisions > 0 {
                    ButlerStatusPill(title: "\(decisions) waiting", systemName: "hand.raised", tone: .warning)
                }
                ButlerStatusPill(title: status.title, systemName: status.systemName, tone: status.tone)
            }
            .padding(.vertical, DesignTokens.Spacing.s3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(goal.title), \(status.title)"
                            + (decisions > 0 ? ", \(decisions) decision\(decisions == 1 ? "" : "s") waiting" : ""))
    }
}

/// Blueprint cards, shared by the Goals section and Library → Blueprints (G6.2).
struct BlueprintList: View {
    let blueprints: [GoalBlueprint]
    let onStart: (GoalBlueprint) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
            Text("BLUEPRINTS").font(ButlerStyle.caption.weight(.semibold))
                .foregroundStyle(ButlerStyle.textSecondary).tracking(1)
            if blueprints.isEmpty {
                ButlerEmptyState(systemName: "square.stack.3d.up.slash", title: "No blueprints available",
                                 message: "This copy of Butler has no goal blueprints installed.")
            }
            ForEach(blueprints) { blueprint in
                ButlerCard {
                    HStack(alignment: .top, spacing: DesignTokens.Spacing.s4) {
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s2) {
                            Text(blueprint.name).font(ButlerStyle.title)
                            Text(blueprint.summary).font(ButlerStyle.body).foregroundStyle(ButlerStyle.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("\(blueprint.stages.count) stages · \(blueprint.documents.count) documents · "
                                 + blueprint.outcomes.prefix(3).joined(separator: ", "))
                                .font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                        }
                        Spacer()
                        Button("Start goal") { onStart(blueprint) }.butlerButton(.primary)
                            .accessibilityLabel("Start a goal from \(blueprint.name)")
                    }
                }
            }
        }
    }
}

private struct StartGoalSheet: View {
    let blueprint: GoalBlueprint
    let onStart: (String) -> Void
    let onCancel: () -> Void
    @State private var title = ""

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s4) {
            Text("Start: \(blueprint.name)").font(ButlerStyle.heading)
            Text(blueprint.summary).font(ButlerStyle.body).foregroundStyle(ButlerStyle.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("Name this goal", text: $title)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Goal name")
            Label("Next, Butler asks a few questions. Nothing runs until you approve the plan.", systemImage: "hand.raised")
                .font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
            HStack {
                Spacer()
                Button("Cancel", action: onCancel).butlerButton(.ghost).keyboardShortcut(.cancelAction)
                Button("Start") { onStart(title) }.butlerButton(.primary).keyboardShortcut(.defaultAction)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(DesignTokens.Spacing.s5)
        .frame(width: 460)
    }
}
