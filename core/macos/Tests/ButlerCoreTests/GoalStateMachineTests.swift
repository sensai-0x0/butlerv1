import ButlerCore
import Foundation
import Testing

/// Drives a goal through events and fails the test on the first refused event.
struct GoalDriver {
    let blueprint: GoalBlueprint
    var goal: GoalInstance
    var now: Int64 = 1_000

    init(_ name: String = "full") throws {
        blueprint = try GoalFixtures.blueprint(name)
        goal = GoalInstance(id: "g1", blueprint: blueprint, title: "My consultancy", nowMs: 0)
    }

    @discardableResult
    mutating func apply(_ event: GoalEvent) -> GoalTransitionError? {
        now += 1
        switch GoalStateMachine.apply(event, to: goal, blueprint: blueprint, nowMs: now) {
        case let .success(next):
            goal = next
            return nil
        case let .failure(error):
            return error
        }
    }

    mutating func must(_ event: GoalEvent, sourceLocation: SourceLocation = #_sourceLocation) {
        if let error = apply(event) { Issue.record("\(event) refused: \(error)", sourceLocation: sourceLocation) }
    }

    func state(_ id: String) -> StageDisplayState? { GoalProgress.displayState(of: id, in: goal, blueprint: blueprint) }

    /// Answers every required question for the full fixture as a sole trader.
    mutating func answerFull(structure: String = "Sole trader") {
        must(.answer(questionID: "business_idea", text: "Tech consultancy", provenance: .userProvided))
        must(.answer(questionID: "structure", text: structure, provenance: .userProvided))
    }

    mutating func finish(_ id: String, acknowledge: Bool = false) {
        if state(id) == .ready { must(.startStage(id)) }
        must(.submitForReview(id, generation: goal.stages[id]?.startedAtGeneration ?? -1))
        must(.approveStage(id, acknowledgedProfessionalReview: acknowledge))
    }
}

@Suite("Goal discovery and planning")
struct GoalDiscoveryPlanningTests {
    @Test("answers are validated against the question kind")
    func answerValidation() throws {
        var d = try GoalDriver()
        #expect(d.apply(.answer(questionID: "structure", text: "Trust", provenance: .userProvided))
            == .invalidAnswer(.notAChoice))
        #expect(d.apply(.answer(questionID: "budget", text: "lots", provenance: .userProvided))
            == .invalidAnswer(.notANumber))
        #expect(d.apply(.answer(questionID: "business_idea", text: "Draft", provenance: .modelEstimate))
            == .invalidAnswer(.modelCannotAnswer))
        #expect(d.apply(.answer(questionID: "nope", text: "x", provenance: .userProvided))
            == .invalidAnswer(.unknownQuestion("nope")))
        d.must(.answer(questionID: "budget", text: "$15,000", provenance: .userProvided))
        #expect(d.goal.answers["budget"]?.text == "15000")
        d.must(.answer(questionID: "budget", text: nil, provenance: .deferred))
        #expect(d.goal.answers["budget"] == GoalValue(text: nil, provenance: .deferred, updatedAtMs: d.now))
    }

    @Test("a plan cannot be proposed until every required question is answered or assumed")
    func requiredBeforePlan() throws {
        var d = try GoalDriver()
        d.must(.answer(questionID: "business_idea", text: "Tech consultancy", provenance: .userProvided))
        d.must(.answer(questionID: "structure", text: nil, provenance: .deferred))
        #expect(d.apply(.proposePlan) == .missingRequiredAnswers(["structure"]))
        d.must(.answer(questionID: "structure", text: "Company", provenance: .assumed))
        d.must(.proposePlan)
        #expect(d.goal.phase == .planProposed)
        #expect(d.goal.plan?.included == ["discovery", "registration", "financials", "review"])
    }

    @Test("conditions personalise the plan")
    func conditions() throws {
        var d = try GoalDriver()
        d.answerFull()
        d.must(.proposePlan)
        #expect(d.goal.plan?.included == ["discovery", "financials", "review"])
        #expect(d.goal.plan?.excluded == ["registration": .conditionNotMet])
    }

    @Test("only stages nothing else reads can be removed, and only before approval")
    func removal() throws {
        var d = try GoalDriver()
        d.answerFull()
        d.must(.proposePlan)
        #expect(d.apply(.removeStage("discovery")) == .notRemovable("discovery"))
        d.must(.removeStage("review"))
        #expect(d.goal.plan?.excluded["review"] == .removedByUser)
        d.must(.restoreStage("review"))
        #expect(d.goal.plan?.included.contains("review") == true)
        d.must(.approvePlan)
        #expect(d.apply(.removeStage("review")) == .wrongPhase(expected: [.planProposed], actual: .active))
    }

    @Test("approving the plan makes root stages ready and blocks the rest")
    func approvePlan() throws {
        var d = try GoalDriver()
        d.answerFull()
        #expect(d.apply(.approvePlan) == .wrongPhase(expected: [.planProposed], actual: .discovery))
        d.must(.proposePlan)
        d.must(.approvePlan)
        #expect(d.goal.phase == .active)
        #expect(d.state("discovery") == .ready)
        #expect(d.state("financials") == .blocked)
        #expect(d.state("registration") == .skipped)
        #expect(GoalProgress.waitingOn("financials", in: d.goal, blueprint: d.blueprint) == ["discovery"])
    }

    @Test("changing a plan-deciding answer after approval proposes a new plan and keeps work")
    func replan() throws {
        var d = try GoalDriver()
        d.answerFull()
        d.must(.proposePlan)
        d.must(.approvePlan)
        d.finish("discovery")
        d.must(.answer(questionID: "structure", text: "Company", provenance: .userProvided))
        #expect(d.goal.phase == .planProposed)
        #expect(d.goal.plan?.included.contains("registration") == true)
        #expect(d.goal.stages["discovery"]?.state == .stale, "discovery reads the structure answer")
        d.must(.approvePlan)
        #expect(d.state("registration") == .blocked)
    }
}

@Suite("Goal stage state machine")
struct GoalStageStateTests {
    private func active() throws -> GoalDriver {
        var d = try GoalDriver()
        d.answerFull()
        d.must(.proposePlan)
        d.must(.approvePlan)
        return d
    }

    @Test("the happy path completes the goal, and only the user approves")
    func happyPath() throws {
        var d = try active()
        d.finish("discovery")
        #expect(d.state("discovery") == .approved)
        #expect(d.state("financials") == .ready)
        d.must(.startStage("financials"))
        d.must(.submitForReview("financials", generation: d.goal.stages["financials"]!.startedAtGeneration!))
        #expect(d.apply(.approveStage("financials", acknowledgedProfessionalReview: false))
            == .professionalReviewNotAcknowledged)
        d.must(.approveStage("financials", acknowledgedProfessionalReview: true))
        #expect(d.goal.stages["financials"]?.professionalReviewAcknowledged == true)
        d.finish("review")
        #expect(d.goal.phase == .completed)
        #expect(GoalProgress.pendingDecisions(d.goal, blueprint: d.blueprint).isEmpty)
    }

    @Test("a stage cannot start before its dependencies are approved")
    func notReady() throws {
        var d = try active()
        #expect(d.apply(.startStage("review")) == .notReady(stage: "review", waitingOn: ["financials"]))
        #expect(d.apply(.startStage("registration")) == .stageNotInPlan("registration"))
        #expect(d.apply(.startStage("ghost")) == .unknownStage("ghost"))
    }

    @Test("results from an older start cannot advance a stage")
    func staleResult() throws {
        var d = try active()
        d.must(.startStage("discovery"))
        let started = d.goal.stages["discovery"]!.startedAtGeneration!
        #expect(d.apply(.submitForReview("discovery", generation: started + 1))
            == .staleGeneration(expected: started, got: started + 1))
        d.must(.submitForReview("discovery", generation: started))
        d.must(.requestChanges("discovery"))
        #expect(d.state("discovery") == .inProgress)
    }

    @Test("reopening an approved stage marks downstream work stale and bumps the generation")
    func reopen() throws {
        var d = try active()
        d.finish("discovery")
        d.finish("financials", acknowledge: true)
        d.must(.startStage("review"))
        let generation = d.goal.generation
        d.must(.reopenStage("discovery"))
        #expect(d.goal.generation == generation + 1)
        #expect(d.state("discovery") == .inProgress)
        #expect(d.goal.stages["discovery"]?.revisions == 1)
        #expect(d.state("financials") == .stale)
        #expect(d.state("review") == .stale)
        #expect(d.apply(.reopenStage("financials")) == .notReady(stage: "financials", waitingOn: ["discovery"]))
        d.finish("discovery")
        d.must(.reopenStage("financials"))
        #expect(d.goal.stages["financials"]?.revisions == 0, "restarting stale work is not a revision")
    }

    @Test("revision cycles are bounded by the blueprint")
    func revisionLimit() throws {
        var d = try GoalDriver("minimal")
        d.must(.answer(questionID: "goal", text: "Ship it", provenance: .userProvided))
        d.must(.proposePlan)
        d.must(.approvePlan)
        d.finish("plan")
        #expect(d.goal.phase == .completed)
        d.must(.reopenStage("plan"))
        #expect(d.goal.phase == .active)
        d.must(.submitForReview("plan", generation: d.goal.stages["plan"]!.startedAtGeneration!))
        d.must(.approveStage("plan", acknowledgedProfessionalReview: false))
        #expect(d.apply(.reopenStage("plan")) == .revisionLimitReached(max: 1))
    }

    @Test("an assumed answer blocks approval of stages that read it until confirmed")
    func assumptionsGateApproval() throws {
        var d = try GoalDriver()
        d.must(.answer(questionID: "business_idea", text: "Tech consultancy", provenance: .assumed))
        d.must(.answer(questionID: "structure", text: "Sole trader", provenance: .userProvided))
        d.must(.proposePlan)
        d.must(.approvePlan)
        d.must(.startStage("discovery"))
        d.must(.submitForReview("discovery", generation: d.goal.stages["discovery"]!.startedAtGeneration!))
        #expect(d.apply(.approveStage("discovery", acknowledgedProfessionalReview: false))
            == .unconfirmedAssumptions(["business_idea"]))
        let decisions = GoalProgress.pendingDecisions(d.goal, blueprint: d.blueprint)
        #expect(decisions.contains(.confirmAssumption("business_idea")))
        #expect(decisions.contains(.reviewStage("discovery")))
        d.must(.answer(questionID: "business_idea", text: "Tech consultancy", provenance: .userProvided))
        #expect(d.state("discovery") == .awaitingReview, "confirming the same text does not invalidate work")
        d.must(.approveStage("discovery", acknowledgedProfessionalReview: false))
    }

    @Test("changing an answer marks approved readers and their dependents stale")
    func answerChangeStales() throws {
        var d = try active()
        d.finish("discovery")
        d.finish("financials", acknowledge: true)
        d.must(.answer(questionID: "budget", text: "20000", provenance: .userProvided))
        #expect(d.state("discovery") == .approved, "discovery does not read the budget")
        #expect(d.state("financials") == .stale)
        let decisions = GoalProgress.pendingDecisions(d.goal, blueprint: d.blueprint)
        #expect(decisions.contains(.revisitStale("financials")))
    }

    @Test("every stage action follows the transition table")
    func transitionTable() throws {
        for action in StageAction.allCases {
            for (from, to) in GoalStateMachine.stageTransitions[action] ?? [:] {
                #expect(StageDisplayState.allCases.contains(from))
                #expect(StoredStageState.allCases.contains(to))
            }
        }
        #expect(GoalStateMachine.stageTransitions[.approve] == [.awaitingReview: .approved])
        #expect(GoalStateMachine.stageTransitions[.start] == [.ready: .inProgress])
        // Nothing but `approve` ever reaches `approved`.
        for action in StageAction.allCases where action != .approve {
            #expect(!(GoalStateMachine.stageTransitions[action] ?? [:]).values.contains(.approved))
        }
    }
}

@Suite("Goal re-plan regressions")
struct GoalReplanRegressionTests {
    /// Stage `extra` only exists for mode "a"; `work` depends on it but does not read the mode.
    private func blueprint() throws -> GoalBlueprint {
        let json: [String: Any] = [
            "id": "replan", "version": "1.0.0", "name": "Replan", "category": "project", "summary": "Replan",
            "outcomes": ["Done"],
            "discovery": [
                ["id": "topic", "prompt": "Topic?", "kind": "text", "required": true],
                ["id": "mode", "prompt": "Mode?", "kind": "choice", "choices": ["a", "b"], "required": true]
            ],
            "documents": [["id": "doc", "name": "Doc", "kind": "markdown",
                           "sections": [["id": "body", "title": "Body"]]]],
            "stages": [
                ["id": "extra", "name": "Extra", "summary": "Extra", "dependsOn": [String](),
                 "when": ["answer": "mode", "in": ["a"]],
                 "tasks": [["id": "t1", "name": "T1", "capability": "userInput", "required": true,
                            "inputs": [String]()]],
                 "outputs": [String]()],
                ["id": "work", "name": "Work", "summary": "Work", "dependsOn": ["extra"],
                 "tasks": [["id": "t2", "name": "T2", "capability": "userInput", "required": true,
                            "inputs": ["answer:topic"]]],
                 "outputs": ["doc"]]
            ],
            "governance": ["maxRevisionsPerStage": 2]
        ]
        return try GoalBlueprintLoader.load(try JSONSerialization.data(withJSONObject: json)).get()
    }

    @Test("work done before a new upstream stage joined the plan goes stale")
    func addedUpstreamStalesDownstream() throws {
        let bp = try blueprint()
        var goal = GoalInstance(id: "g", blueprint: bp, title: "Replan", nowMs: 0)
        func apply(_ event: GoalEvent) throws {
            goal = try GoalStateMachine.apply(event, to: goal, blueprint: bp, nowMs: 1).get()
        }
        try apply(.answer(questionID: "topic", text: "x", provenance: .userProvided))
        try apply(.answer(questionID: "mode", text: "b", provenance: .userProvided))
        try apply(.proposePlan)
        try apply(.approvePlan)
        try apply(.startStage("work"))
        try apply(.submitForReview("work", generation: goal.stages["work"]!.startedAtGeneration!))
        try apply(.approveStage("work", acknowledgedProfessionalReview: false))
        #expect(goal.phase == .completed)
        try apply(.answer(questionID: "mode", text: "a", provenance: .userProvided))
        #expect(goal.phase == .planProposed)
        #expect(goal.stages["work"]?.state == .stale)
        try apply(.approvePlan)
        #expect(GoalProgress.displayState(of: "extra", in: goal, blueprint: bp) == .ready)
        #expect(goal.phase == .active)
    }
}
