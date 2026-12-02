import Foundation

/// Everything that can happen to a goal. Each is an explicit user action, or (only for
/// `submitForReview`) the result of work the user started.
public enum GoalEvent: Equatable, Sendable {
    case rename(String)
    case answer(questionID: String, text: String?, provenance: Provenance)
    case proposePlan
    case removeStage(String)
    case restoreStage(String)
    case approvePlan
    case startStage(String)
    /// Work for the stage is ready to look at. `generation` is the stage's `startedAtGeneration`.
    case submitForReview(String, generation: Int)
    case requestChanges(String)
    case approveStage(String, acknowledgedProfessionalReview: Bool)
    case reopenStage(String)
}

public enum GoalTransitionError: Error, Equatable, Sendable {
    case blueprintMismatch
    case invalidTitle
    case wrongPhase(expected: [GoalPhase], actual: GoalPhase)
    case invalidAnswer(GoalDiscovery.AnswerError)
    case missingRequiredAnswers([String])
    case unknownStage(String)
    case stageNotInPlan(String)
    case notRemovable(String)
    case illegalTransition(stage: String, from: StageDisplayState, action: StageAction)
    case notReady(stage: String, waitingOn: [String])
    case staleGeneration(expected: Int, got: Int)
    case professionalReviewNotAcknowledged
    case unconfirmedAssumptions([String])
    case revisionLimitReached(max: Int)
}

public enum StageAction: String, CaseIterable, Sendable {
    case start, submit, requestChanges, approve, reopen
}

/// The deterministic authority over goal state (guided-goals G3.3). A pure function from
/// (goal, event) to a new goal or a refusal; it never mutates its input and never calls a model.
public enum GoalStateMachine {
    public static let maxTitleLength = 120

    /// Legal stage moves, as data. Anything not listed is refused. Only `approve` reaches `approved`.
    public static let stageTransitions: [StageAction: [StageDisplayState: StoredStageState]] = [
        .start: [.ready: .inProgress],
        .submit: [.inProgress: .awaitingReview],
        .requestChanges: [.awaitingReview: .inProgress],
        .approve: [.awaitingReview: .approved],
        .reopen: [.approved: .inProgress, .stale: .inProgress]
    ]

    public static func apply(
        _ event: GoalEvent, to goal: GoalInstance, blueprint: GoalBlueprint, nowMs: Int64
    ) -> Result<GoalInstance, GoalTransitionError> {
        guard goal.blueprintID == blueprint.id, goal.blueprintVersion == blueprint.version else {
            return .failure(.blueprintMismatch)
        }
        let result: Result<GoalInstance, GoalTransitionError>
        switch event {
        case let .rename(title): result = rename(goal, to: title)
        case let .answer(id, text, provenance):
            result = GoalInputs.answer(goal, id, text, provenance, blueprint: blueprint, nowMs: nowMs)
        case .proposePlan: result = GoalInputs.proposePlan(goal, blueprint: blueprint)
        case let .removeStage(id): result = GoalInputs.setRemoved(goal, id, removed: true, blueprint: blueprint)
        case let .restoreStage(id): result = GoalInputs.setRemoved(goal, id, removed: false, blueprint: blueprint)
        case .approvePlan: result = GoalInputs.approvePlan(goal, blueprint: blueprint)
        case let .startStage(id): result = stage(goal, id, .start, blueprint: blueprint)
        case let .submitForReview(id, generation): result = submit(goal, id, generation, blueprint: blueprint)
        case let .requestChanges(id): result = stage(goal, id, .requestChanges, blueprint: blueprint)
        case let .approveStage(id, acknowledged): result = approve(goal, id, acknowledged, blueprint: blueprint)
        case let .reopenStage(id): result = reopen(goal, id, blueprint: blueprint)
        }
        return result.map { next in
            var stamped = next
            stamped.updatedAtMs = nowMs
            return stamped
        }
    }

    private static func rename(_ goal: GoalInstance, to title: String) -> Result<GoalInstance, GoalTransitionError> {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxTitleLength else { return .failure(.invalidTitle) }
        var next = goal
        next.title = trimmed
        return .success(next)
    }

    /// Checks phase, membership, and the transition table, then moves the stage.
    static func stage(
        _ goal: GoalInstance, _ id: String, _ action: StageAction, blueprint: GoalBlueprint
    ) -> Result<GoalInstance, GoalTransitionError> {
        guard goal.phase == .active || goal.phase == .completed else {
            return .failure(.wrongPhase(expected: [.active, .completed], actual: goal.phase))
        }
        guard blueprint.stage(id) != nil else { return .failure(.unknownStage(id)) }
        guard goal.plan?.included.contains(id) == true,
              let from = GoalProgress.displayState(of: id, in: goal, blueprint: blueprint)
        else { return .failure(.stageNotInPlan(id)) }
        if from == .blocked, action == .start {
            return .failure(.notReady(stage: id, waitingOn: GoalProgress.waitingOn(id, in: goal, blueprint: blueprint)))
        }
        guard let to = stageTransitions[action]?[from] else {
            return .failure(.illegalTransition(stage: id, from: from, action: action))
        }
        var next = goal
        var progress = next.stages[id] ?? StageProgress(state: .notStarted)
        progress.state = to
        if to == .inProgress, action != .requestChanges || progress.startedAtGeneration == nil {
            progress.startedAtGeneration = next.generation
        }
        next.stages[id] = progress
        next.phase = GoalProgress.isComplete(next) ? .completed : .active
        return .success(next)
    }

    private static func submit(
        _ goal: GoalInstance, _ id: String, _ generation: Int, blueprint: GoalBlueprint
    ) -> Result<GoalInstance, GoalTransitionError> {
        if let started = goal.stages[id]?.startedAtGeneration, goal.stages[id]?.state == .inProgress,
           started != generation {
            return .failure(.staleGeneration(expected: started, got: generation))
        }
        return stage(goal, id, .submit, blueprint: blueprint)
    }

    private static func approve(
        _ goal: GoalInstance, _ id: String, _ acknowledged: Bool, blueprint: GoalBlueprint
    ) -> Result<GoalInstance, GoalTransitionError> {
        guard let spec = blueprint.stage(id) else { return .failure(.unknownStage(id)) }
        if GoalProgress.displayState(of: id, in: goal, blueprint: blueprint) == .awaitingReview {
            if spec.needsProfessionalReview, !acknowledged { return .failure(.professionalReviewNotAcknowledged) }
            let assumed = GoalProgress.assumedInputs(of: id, in: goal, blueprint: blueprint)
            if !assumed.isEmpty { return .failure(.unconfirmedAssumptions(assumed)) }
        }
        return stage(goal, id, .approve, blueprint: blueprint).map { next in
            var acknowledgedGoal = next
            acknowledgedGoal.stages[id]?.professionalReviewAcknowledged = spec.needsProfessionalReview && acknowledged
            return acknowledgedGoal
        }
    }

    /// Reopens approved or stale work. Downstream started work goes stale and the generation bumps.
    /// Only reopening approved work counts against `maxRevisionsPerStage`.
    private static func reopen(
        _ goal: GoalInstance, _ id: String, blueprint: GoalBlueprint
    ) -> Result<GoalInstance, GoalTransitionError> {
        let from = GoalProgress.displayState(of: id, in: goal, blueprint: blueprint)
        let waiting = GoalProgress.waitingOn(id, in: goal, blueprint: blueprint)
        if from == .stale || from == .approved, !waiting.isEmpty {
            return .failure(.notReady(stage: id, waitingOn: waiting))
        }
        let revisions = goal.stages[id]?.revisions ?? 0
        let max = blueprint.governance.maxRevisionsPerStage
        if from == .approved, revisions >= max { return .failure(.revisionLimitReached(max: max)) }
        var bumped = goal
        bumped.generation += 1
        return stage(bumped, id, .reopen, blueprint: blueprint).map { next in
            var reopened = GoalInputs.invalidate(downstreamOf: [id], in: next, blueprint: blueprint)
            if from == .approved { reopened.stages[id]?.revisions = revisions + 1 }
            reopened.phase = .active
            return reopened
        }
    }
}
