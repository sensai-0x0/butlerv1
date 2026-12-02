import Foundation

/// Builds the personalised plan from a blueprint and the answers (guided-goals G3.1). Pure and
/// deterministic: personalisation comes only from the blueprint's declarative `when` conditions.
public enum GoalPlanner {
    public struct PlanDiff: Equatable, Sendable {
        public let added: [String]
        public let removed: [String]
        public var isEmpty: Bool { added.isEmpty && removed.isEmpty }
    }

    /// Stages whose condition matches the answers, minus those the user removed.
    /// A condition on an unanswered or deferred question is not met.
    public static func plan(
        _ blueprint: GoalBlueprint, answers: [String: GoalValue], removed: Set<String> = []
    ) -> GoalPlan {
        var included: [String] = []
        var excluded: [String: GoalPlan.Exclusion] = [:]
        for stage in blueprint.stages {
            if !conditionMet(stage.when, answers: answers) {
                excluded[stage.id] = .conditionNotMet
            } else if removed.contains(stage.id) {
                excluded[stage.id] = .removedByUser
            } else {
                included.append(stage.id)
            }
        }
        return GoalPlan(included: included, excluded: excluded)
    }

    public static func conditionMet(_ condition: GoalBlueprint.Condition?, answers: [String: GoalValue]) -> Bool {
        guard let condition else { return true }
        guard let value = answers[condition.answer], value.satisfiesRequirement, let text = value.text else {
            return false
        }
        return condition.values.contains(text)
    }

    /// Question ids that decide which stages are in the plan.
    public static func planDeciders(_ blueprint: GoalBlueprint) -> Set<String> {
        Set(blueprint.stages.compactMap { $0.when?.answer })
    }

    /// A stage the user may remove: nothing else in the plan reads the documents it produces.
    /// Removing a stage whose output feeds another stage would break a required edge.
    public static func isRemovable(_ stageID: String, plan: GoalPlan, blueprint: GoalBlueprint) -> Bool {
        guard let stage = blueprint.stage(stageID), plan.included.contains(stageID) else { return false }
        let outputs = Set(stage.outputs)
        return !plan.included.contains { otherID in
            guard otherID != stageID, let other = blueprint.stage(otherID) else { return false }
            return other.tasks.contains { task in
                task.inputs.contains { if case let .document(id) = $0 { outputs.contains(id) } else { false } }
            }
        }
    }

    /// What a re-plan would change, shown before anything is replaced (G3.1.4).
    public static func diff(from old: GoalPlan?, to new: GoalPlan) -> PlanDiff {
        let before = Set(old?.included ?? [])
        let after = Set(new.included)
        return PlanDiff(
            added: new.included.filter { !before.contains($0) },
            removed: (old?.included ?? []).filter { !after.contains($0) }
        )
    }

    /// Stages the user removed, so a re-plan keeps their choice.
    public static func removedByUser(_ plan: GoalPlan?) -> Set<String> {
        Set((plan?.excluded ?? [:]).filter { $0.value == .removedByUser }.keys)
    }

    /// The dependency graph over the whole blueprint. Excluded stages count as satisfied.
    public static func graph(_ blueprint: GoalBlueprint) -> StageGraph? {
        try? StageGraph(blueprint.stages)
    }

    /// Included stages that read `questionID` directly.
    public static func readers(ofAnswer questionID: String, plan: GoalPlan, blueprint: GoalBlueprint) -> [String] {
        plan.included.filter { id in
            blueprint.stage(id)?.tasks.contains { $0.inputs.contains(.answer(questionID)) } == true
        }
    }
}
