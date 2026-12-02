import ButlerCore
import Foundation
import Testing

private struct FullBlueprintSource: BlueprintSource {
    func load() throws -> [BlueprintSourceEntry] {
        [BlueprintSourceEntry(name: "full.json", data: try GoalFixtures.data("valid", "full"))]
    }
}

private actor Consent {
    var on: Bool
    init(_ on: Bool) { self.on = on }
    func set(_ value: Bool) { on = value }
}

/// Completes the full fixture goal as a sole trader through the coordinator.
private func completeGoal(_ c: GoalCoordinator, id: String) async throws {
    _ = try await c.startGoal(blueprintID: "fixture-business", title: "Goal \(id)").get()
    let events: [GoalEvent] = [
        .answer(questionID: "business_idea", text: "Consultancy", provenance: .userProvided),
        .answer(questionID: "structure", text: "Sole trader", provenance: .userProvided),
        .answer(questionID: "budget", text: nil, provenance: .deferred),
        .proposePlan, .approvePlan
    ]
    for event in events { _ = try await c.apply(event, goalID: id).get() }
    for stage in ["discovery", "financials", "review"] {
        _ = try await c.apply(.startStage(stage), goalID: id).get()
        let ws = try await c.workspace(goalID: id).get()
        for docID in ws.blueprint.stage(stage)?.outputs ?? [] {
            for section in ws.blueprint.document(docID)?.sections ?? [] {
                _ = try await c.editDocument(goalID: id, documentID: docID, sectionIDs: [section.id], text: "Mine").get()
            }
        }
        let started = try await c.workspace(goalID: id).get().goal.stages[stage]!.startedAtGeneration!
        _ = try await c.apply(.submitForReview(stage, generation: started), goalID: id).get()
        _ = try await c.apply(.approveStage(stage, acknowledgedProfessionalReview: true), goalID: id).get()
    }
}

@Suite("Goal memory (guided-goals G7)")
struct GoalMemoryTests {
    private func coordinator(_ repo: InMemoryGoalRepository, consent: Consent, ids: [String]) -> GoalCoordinator {
        let queue = IDQueue(ids)
        return GoalCoordinator(repository: repo, registry: BlueprintRegistry(source: FullBlueprintSource()),
                               router: CapabilityRouter(adapters: []), now: { 10 },
                               makeID: { queue.next() }, rememberGoals: { await consent.on })
    }

    @Test("an episode is recorded on completion only with consent, and remembers confirmed answers only")
    func recordsWithConsent() async throws {
        let repo = InMemoryGoalRepository()
        let consent = Consent(false)
        let c = coordinator(repo, consent: consent, ids: ["a", "b"])
        try await completeGoal(c, id: "a")
        #expect(try await repo.listEpisodes().isEmpty, "no consent, no memory")
        await consent.set(true)
        try await completeGoal(c, id: "b")
        let episode = try #require(try await repo.listEpisodes().first)
        #expect(episode.goalID == "b")
        #expect(episode.confirmedAnswers == ["business_idea": "Consultancy", "structure": "Sole trader"])
        #expect(episode.deferredOrAssumed == ["budget"])
        #expect(episode.includedStages == ["discovery", "financials", "review"])
        _ = try await c.deleteGoal(id: "b").get()
        #expect(try await repo.listEpisodes().isEmpty, "deleting a goal forgets its episode")
    }

    @Test("prefill offers remembered answers as assumptions and never overwrites")
    func prefill() async throws {
        let repo = InMemoryGoalRepository()
        let consent = Consent(true)
        let c = coordinator(repo, consent: consent, ids: ["done", "next"])
        try await completeGoal(c, id: "done")
        _ = try await c.startGoal(blueprintID: "fixture-business", title: "Expansion").get()
        _ = try await c.apply(.answer(questionID: "business_idea", text: "Expand to NZ", provenance: .userProvided), goalID: "next").get()
        let ws = try await c.prefill(goalID: "next", fromEpisode: "done").get()
        #expect(ws.goal.answers["business_idea"]?.text == "Expand to NZ")
        #expect(ws.goal.answers["structure"] == GoalValue(text: "Sole trader", provenance: .assumed, updatedAtMs: 10))
        #expect(ws.decisions.contains(.confirmAssumption("structure")))
        await consent.set(false)
        #expect(await c.episodes().isEmpty, "without consent, memory is not read either")
    }

    @Test("learnings need enough episodes and a clear majority, and are proposals only")
    func learnings() throws {
        let bp = try GoalFixtures.blueprint()
        func episode(_ id: String, reopened: Bool, deferred: Bool) -> GoalEpisode {
            GoalEpisode(goalID: id, blueprintID: bp.id, blueprintVersion: bp.version, title: id, completedAtMs: 0,
                        confirmedAnswers: [:], deferredOrAssumed: deferred ? ["budget"] : [],
                        revisions: ["financials": reopened ? 1 : 0], includedStages: ["financials"])
        }
        let two = [episode("1", reopened: true, deferred: true), episode("2", reopened: true, deferred: true)]
        #expect(GoalLearnings.propose(from: two, blueprint: bp).isEmpty, "too little evidence")
        let three = two + [episode("3", reopened: false, deferred: false)]
        #expect(GoalLearnings.propose(from: three, blueprint: bp) == [
            GoalLearning(blueprintID: bp.id, kind: .stageOftenReopened("financials"), occurrences: 2, evidence: 3),
            GoalLearning(blueprintID: bp.id, kind: .questionOftenUnanswered("budget"), occurrences: 2, evidence: 3)
        ])
        let otherBlueprint = three.map { var e = $0; e.blueprintID = "other"; return e }
        #expect(GoalLearnings.propose(from: otherBlueprint, blueprint: bp).isEmpty)
    }

    @Test("only completed goals become episodes")
    func onlyCompleted() throws {
        let bp = try GoalFixtures.blueprint()
        #expect(GoalEpisode.from(GoalInstance(id: "g", blueprint: bp, title: "t", nowMs: 0), nowMs: 1) == nil)
    }
}

final class IDQueue: @unchecked Sendable {
    private var ids: [String]
    private let lock = NSLock()
    init(_ ids: [String]) { self.ids = ids }
    func next() -> String {
        lock.lock(); defer { lock.unlock() }
        return ids.isEmpty ? UUID().uuidString : ids.removeFirst()
    }
}
