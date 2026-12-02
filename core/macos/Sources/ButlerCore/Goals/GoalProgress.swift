import Foundation

/// What the UI shows for a stage. `blocked` and `ready` are derived, never stored.
public enum StageDisplayState: String, CaseIterable, Sendable {
    case blocked, ready, inProgress, awaitingReview, approved, stale, skipped
}

/// Something only the user can do next. Drives the Goals badge and the "Decisions waiting" list.
public enum GoalDecision: Equatable, Hashable, Sendable {
    case answerRequired(String)
    case approvePlan
    case confirmAssumption(String)
    case reviewStage(String)
    case revisitStale(String)
}

/// Derived views over a goal. Pure functions of the stored instance and its blueprint.
public enum GoalProgress {
    public static func displayState(
        of stageID: String, in goal: GoalInstance, blueprint: GoalBlueprint
    ) -> StageDisplayState? {
        guard blueprint.stage(stageID) != nil else { return nil }
        guard let plan = goal.plan, plan.included.contains(stageID) else { return .skipped }
        switch goal.stages[stageID]?.state ?? .notStarted {
        case .notStarted:
            return waitingOn(stageID, in: goal, blueprint: blueprint).isEmpty ? .ready : .blocked
        case .inProgress: return .inProgress
        case .awaitingReview: return .awaitingReview
        case .approved: return .approved
        case .stale: return .stale
        case .skipped: return .skipped
        }
    }

    /// Direct dependencies in the plan that are not yet approved. Excluded stages count as satisfied.
    public static func waitingOn(_ stageID: String, in goal: GoalInstance, blueprint: GoalBlueprint) -> [String] {
        guard let stage = blueprint.stage(stageID) else { return [] }
        let included = Set(goal.plan?.included ?? [])
        return stage.dependsOn.filter { dep in
            included.contains(dep) && goal.stages[dep]?.state != .approved
        }
    }

    /// True when the plan is approved and every included stage is approved.
    public static func isComplete(_ goal: GoalInstance) -> Bool {
        guard let plan = goal.plan, goal.phase != .discovery, goal.phase != .planProposed else { return false }
        return plan.included.allSatisfy { goal.stages[$0]?.state == .approved }
    }

    /// Answers with `assumed` provenance read by `stageID`'s tasks.
    public static func assumedInputs(of stageID: String, in goal: GoalInstance, blueprint: GoalBlueprint) -> [String] {
        guard let stage = blueprint.stage(stageID) else { return [] }
        var seen = Set<String>()
        return stage.tasks.flatMap(\.inputs).compactMap { input in
            guard case let .answer(id) = input, goal.answers[id]?.provenance == .assumed,
                  seen.insert(id).inserted else { return nil }
            return id
        }
    }

    /// Everything waiting on the user, most blocking first.
    public static func pendingDecisions(_ goal: GoalInstance, blueprint: GoalBlueprint) -> [GoalDecision] {
        switch goal.phase {
        case .discovery:
            return GoalDiscovery.missingRequired(blueprint, answers: goal.answers).map(GoalDecision.answerRequired)
                + GoalDiscovery.unconfirmedAssumptions(blueprint, answers: goal.answers).map(GoalDecision.confirmAssumption)
        case .planProposed:
            return [.approvePlan]
                + GoalDiscovery.unconfirmedAssumptions(blueprint, answers: goal.answers).map(GoalDecision.confirmAssumption)
        case .active, .completed:
            let included = goal.plan?.included ?? []
            let assumptions = GoalDiscovery.unconfirmedAssumptions(blueprint, answers: goal.answers)
            let reviews = included.filter { goal.stages[$0]?.state == .awaitingReview }
            let stale = included.filter { goal.stages[$0]?.state == .stale }
            return assumptions.map(GoalDecision.confirmAssumption)
                + reviews.map(GoalDecision.reviewStage)
                + stale.map(GoalDecision.revisitStale)
        }
    }
}
