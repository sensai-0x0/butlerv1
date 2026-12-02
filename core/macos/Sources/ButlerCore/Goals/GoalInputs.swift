import Foundation

/// Answer and plan events for `GoalStateMachine`, plus invalidation when inputs change (G3.4, G3.5).
enum GoalInputs {
    static func answer(
        _ goal: GoalInstance, _ questionID: String, _ text: String?, _ provenance: Provenance,
        blueprint: GoalBlueprint, nowMs: Int64
    ) -> Result<GoalInstance, GoalTransitionError> {
        let normalised: String?
        switch GoalDiscovery.validate(text, provenance: provenance, for: questionID, in: blueprint) {
        case let .success(value): normalised = value
        case let .failure(error): return .failure(.invalidAnswer(error))
        }
        var next = goal
        let previous = goal.answers[questionID]
        next.answers[questionID] = GoalValue(text: normalised, provenance: provenance, updatedAtMs: nowMs)
        guard goal.phase != .discovery, previous?.text != normalised else { return .success(next) }

        next.generation += 1
        if let plan = next.plan {
            let readers = GoalPlanner.readers(ofAnswer: questionID, plan: plan, blueprint: blueprint)
            next = markStale(readers, in: next)
            next = invalidate(downstreamOf: readers, in: next, blueprint: blueprint)
        }
        if GoalPlanner.planDeciders(blueprint).contains(questionID) {
            next = replan(next, blueprint: blueprint)
        }
        if next.phase == .active || next.phase == .completed {
            next.phase = GoalProgress.isComplete(next) ? .completed : .active
        }
        return .success(next)
    }

    static func proposePlan(_ goal: GoalInstance, blueprint: GoalBlueprint) -> Result<GoalInstance, GoalTransitionError> {
        guard goal.phase == .discovery || goal.phase == .planProposed else {
            return .failure(.wrongPhase(expected: [.discovery, .planProposed], actual: goal.phase))
        }
        let missing = GoalDiscovery.missingRequired(blueprint, answers: goal.answers)
        guard missing.isEmpty else { return .failure(.missingRequiredAnswers(missing)) }
        var next = goal
        next.plan = GoalPlanner.plan(blueprint, answers: goal.answers, removed: GoalPlanner.removedByUser(goal.plan))
        next.phase = .planProposed
        return .success(next)
    }

    static func setRemoved(
        _ goal: GoalInstance, _ stageID: String, removed: Bool, blueprint: GoalBlueprint
    ) -> Result<GoalInstance, GoalTransitionError> {
        guard goal.phase == .planProposed, let plan = goal.plan else {
            return .failure(.wrongPhase(expected: [.planProposed], actual: goal.phase))
        }
        guard blueprint.stage(stageID) != nil else { return .failure(.unknownStage(stageID)) }
        var removedSet = GoalPlanner.removedByUser(plan)
        if removed {
            guard GoalPlanner.isRemovable(stageID, plan: plan, blueprint: blueprint) else {
                return .failure(.notRemovable(stageID))
            }
            removedSet.insert(stageID)
        } else {
            guard removedSet.remove(stageID) != nil else { return .failure(.stageNotInPlan(stageID)) }
        }
        var next = goal
        next.plan = GoalPlanner.plan(blueprint, answers: goal.answers, removed: removedSet)
        return .success(next)
    }

    static func approvePlan(_ goal: GoalInstance, blueprint: GoalBlueprint) -> Result<GoalInstance, GoalTransitionError> {
        guard goal.phase == .planProposed, let plan = goal.plan else {
            return .failure(.wrongPhase(expected: [.planProposed], actual: goal.phase))
        }
        let missing = GoalDiscovery.missingRequired(blueprint, answers: goal.answers)
        guard missing.isEmpty else { return .failure(.missingRequiredAnswers(missing)) }
        var next = goal
        for id in plan.included where next.stages[id] == nil || next.stages[id]?.state == .skipped {
            next.stages[id] = StageProgress(state: .notStarted, revisions: next.stages[id]?.revisions ?? 0)
        }
        for id in plan.excluded.keys {
            next.stages[id] = StageProgress(state: .skipped, revisions: next.stages[id]?.revisions ?? 0)
        }
        next.phase = .active
        next.phase = GoalProgress.isComplete(next) ? .completed : .active
        return .success(next)
    }

    /// Started work in `ids` becomes stale.
    static func markStale(_ ids: [String], in goal: GoalInstance) -> GoalInstance {
        var next = goal
        for id in ids {
            guard let state = next.stages[id]?.state,
                  state == .inProgress || state == .awaitingReview || state == .approved
            else { continue }
            next.stages[id]?.state = .stale
        }
        return next
    }

    /// Started work downstream of `ids` (in the plan) becomes stale.
    static func invalidate(downstreamOf ids: [String], in goal: GoalInstance, blueprint: GoalBlueprint) -> GoalInstance {
        guard let graph = GoalPlanner.graph(blueprint) else { return goal }
        let included = Set(goal.plan?.included ?? [])
        var downstream: [String] = []
        for id in ids {
            downstream += graph.descendants(of: id).filter { included.contains($0) && !downstream.contains($0) }
        }
        return markStale(downstream, in: goal)
    }

    /// Recomputes the plan after a plan-deciding answer changed. An approved plan that changes goes
    /// back to `planProposed` for the user to approve again; work on kept stages is preserved.
    private static func replan(_ goal: GoalInstance, blueprint: GoalBlueprint) -> GoalInstance {
        guard let plan = goal.plan else { return goal }
        let updated = GoalPlanner.plan(blueprint, answers: goal.answers, removed: GoalPlanner.removedByUser(plan))
        guard updated != plan else { return goal }
        var next = goal
        next.plan = updated
        // Work that now has a new upstream stage was done without it.
        let added = GoalPlanner.diff(from: plan, to: updated).added
        next = invalidate(downstreamOf: added, in: next, blueprint: blueprint)
        if goal.phase == .active || goal.phase == .completed { next.phase = .planProposed }
        return next
    }
}
