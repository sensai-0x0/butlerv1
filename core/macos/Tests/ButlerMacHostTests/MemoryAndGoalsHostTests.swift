import ButlerCore
import ButlerIntelligenceHost
@testable import ButlerMacHostKit
import CryptoKit
import Foundation
import Testing

@MainActor
@Suite(.serialized) struct MemoryAndGoalsHostTests {
    func makeStore() throws -> (EncryptedStore, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("butler-mem-\(UUID().uuidString)")
        return (try EncryptedStore(directoryURL: dir, encryptionKey: SymmetricKey(size: .bits256)), dir)
    }

    @Test func rankingHelpersAreDeterministic() {
        #expect(LocalMemoryIndex.terms("What did we decide about the Pricing pricing?") == ["decide", "pricing"])
        #expect(LocalMemoryIndex.score(title: "Pricing", body: "annual pricing", terms: ["pricing"]) == 4)
        #expect(LocalMemoryIndex.isSensitive("my password is x") && LocalMemoryIndex.isSensitive("card 4111 1111 1111 1111"))
        #expect(!LocalMemoryIndex.isSensitive("We chose annual pricing."))
        #expect(LocalMemoryIndex.snippet(String(repeating: "a", count: 2000) + " pricing", terms: ["pricing"], radius: 10)
            .contains("pricing"))
    }

    @Test func searchCoversSavedConversationsGoalsAndAuthorizedNotesOnly() async throws {
        let (store, dir) = try makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let notesDir = dir.appendingPathComponent("notes")
        try FileManager.default.createDirectory(at: notesDir, withIntermediateDirectories: true)
        try "Board agreed annual pricing for launch.".write(to: notesDir.appendingPathComponent("Board.md"), atomically: true, encoding: .utf8)
        let notes = LocalMarkdownNotesConnector(authorizedFolders: [notesDir.path])
        let saved = ConversationRecord(id: "c1", createdAtMs: 1, updatedAtMs: 2, saved: true, title: "Pricing chat")
        try await store.saveConversation(saved)
        try await store.replaceConversationTurns([ConversationTurnRecord(id: "t1", conversationID: "c1", atMs: 1, role: .user,
                                                                         text: "pricing options?")], for: saved)
        try await store.saveConversation(ConversationRecord(id: "c2", createdAtMs: 1, updatedAtMs: 3))  // ephemeral: never searched
        let goal = try SuggestedGoalRecord.approved(GoalBlueprintTestsData.blueprint, id: "g1", origin: "person",
                                           registry: ToolRegistry(), nowMs: 1)
        try await store.saveSuggestedGoal(goal)

        let index = LocalMemoryIndex(store: store, notes: notes)
        let hits = try await index.search(query: "pricing launch plan", limit: 10)
        let refs = Set(hits.map(\.sourceRef))
        #expect(refs.contains("conversation:c1") && !refs.contains("conversation:c2"))
        #expect(refs.contains("goal:g1"))
        let note = try #require(hits.first { $0.sourceRef.hasPrefix("note:") })
        #expect(note.title == "Board" && !note.sourceRef.contains("/"))  // opaque: no path leaks to the model
        #expect(try await index.search(query: "the and", limit: 5).isEmpty)
    }

    @Test func goalApprovalIsPersonOnlyAndStepsFollowThePlan() async throws {
        let (store, dir) = try makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let center = SuggestedGoalCenter(store: store)
        #expect(await center.propose(GoalBlueprintTestsData.blueprint, proposalID: "p1") == .queued(proposalID: "p1"))
        #expect(await center.propose(GoalBlueprintTestsData.blueprint, proposalID: "p1") == .duplicate)
        #expect(try await store.listSuggestedGoals().isEmpty)  // nothing exists until approval

        await center.approve("p1")
        let goal = try #require(center.goals.first)
        #expect(goal.steps.map(\.id) == ["research", "outline", "review"])
        await center.setStep(goalID: goal.id, stepID: "review", done: true)  // not ready: refused
        #expect(center.goals[0].steps[2].status == .pending)
        for step in ["research", "outline", "review"] { await center.setStep(goalID: goal.id, stepID: step, done: true) }
        #expect(center.goals[0].isComplete)
        await center.setStep(goalID: goal.id, stepID: "research", done: false)  // a later step depends on it
        #expect(center.goals[0].steps[0].status == .completed)
        #expect(try await store.listSuggestedGoals().first?.isComplete == true)

        _ = await center.propose(GoalBlueprintTestsData.blueprint, proposalID: "p2")
        await center.decline("p2")
        #expect(center.proposals.isEmpty && center.goals.count == 1)
        let types = Set(try await store.listAuditEvents().map(\.eventType))
        #expect(types.isSuperset(of: ["goal.proposed", "goal.approved", "goal.declined"]))
        await center.delete(goalID: goal.id)
        #expect(try await store.listSuggestedGoals().isEmpty)
    }

    @Test func plannerFailureLeavesNoProposal() async {
        let center = SuggestedGoalCenter(store: nil)
        center.planner = SuggestedGoalPlanner { throw RuntimeHostError.notRunning }
        #expect(await center.plan("launch the product") == false)
        #expect(center.proposals.isEmpty && !center.planning)
    }
}

enum GoalBlueprintTestsData {
    static let blueprint = SuggestedGoalBlueprint(title: "Launch plan", objective: "Prepare the launch pricing plan.", steps: [
        .init(id: "research", title: "Collect pricing notes", kind: .manual),
        .init(id: "outline", title: "Outline the plan", kind: .assisted, dependsOn: ["research"]),
        .init(id: "review", title: "Review with Sam", kind: .manual, dependsOn: ["outline"]),
    ])
}
