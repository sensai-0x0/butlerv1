import ButlerCore
@testable import ButlerIntelligenceHost
import Foundation
import Testing

/// Host side of per-turn supervision (ADR-0021): memory tiers, the lesson tool, and the transcript.
actor RecordingTierIndex: MemoryIndexPort {
    private(set) var requested: [Set<MemoryTier>?] = []
    let hits: [MemoryHit] = [
        MemoryHit(id: "r1", title: "Expenses", snippet: "Submit by Friday", sourceRef: "routine:1", sensitive: false,
                  memoryTier: .procedural),
        MemoryHit(id: "n1", title: "Pricing", snippet: "Annual pricing", sourceRef: "note:1", sensitive: false),
    ]
    func search(query: String, limit: Int) async throws -> [MemoryHit] { hits }
    func search(query: String, limit: Int, tiers: Set<MemoryTier>?) async throws -> [MemoryHit] {
        requested.append(tiers)
        return hits.filter { tiers?.contains($0.memoryTier) ?? true }
    }
}

actor RecordingLessonSink: LessonProposalSink {
    private(set) var received: [RuntimeLessonProposal] = []
    func propose(_ proposal: RuntimeLessonProposal, proposalID: String) async -> LessonProposalOutcome {
        if received.contains(proposal) { return .duplicate }
        received.append(proposal)
        return .queued(proposalID: proposalID)
    }
}

@Suite struct SupervisionHostTests {
    private func code(_ error: Error) -> RuntimeErrorCode? {
        if case RuntimeHostError.runtime(let payload) = error { payload.code } else { nil }
    }

    @Test func memorySearchForwardsTiersAndLabelsItems() async throws {
        let index = RecordingTierIndex()
        let broker = MemorySearchBroker(index: index, consent: FakeConsent(true))
        let result = try await broker.search(params: ["query": .string("expenses"), "limit": .int(5),
                                                      "memoryTiers": .array([.string("procedural")])])
        #expect(await index.requested == [[.procedural]])
        guard case .array(let items)? = result["items"], case .object(let first)? = items.first else {
            Issue.record("no items"); return
        }
        #expect(items.count == 1 && first["memoryTier"] == .string("procedural"))
        _ = try await broker.search(params: ["query": .string("x"), "limit": .int(2)])
        #expect(await index.requested.last == .some(nil))
    }

    @Test(arguments: [["working"], ["normative"], ["semantic", "semantic"], [], ["episodic", "semantic", "procedural", "working"]])
    func memorySearchRejectsBadTiers(tiers: [String]) async {
        let broker = MemorySearchBroker(index: RecordingTierIndex(), consent: FakeConsent(true))
        do {
            _ = try await broker.search(params: ["query": .string("x"), "limit": .int(2),
                                                 "memoryTiers": .array(tiers.map(JSONValue.string))])
            Issue.record("expected invalid")
        } catch { #expect(code(error) == .invalidRequest) }
    }

    @Test func defaultTierFilteringForSimpleIndexes() async throws {
        let hits = try await FakeMemoryIndex().search(query: "x", limit: 5, tiers: [.procedural])
        #expect(hits.isEmpty)  // FakeMemoryIndex hits default to semantic
        #expect(MemoryHit(id: "a", title: "t", snippet: "s", sourceRef: "r", sensitive: false, memoryTier: .working)
            .memoryTier == .semantic)  // working is never a searchable label
    }

    private func lessonBroker(sink: LessonProposalSink?) -> ToolProposalBroker {
        let registry = ToolRegistry()
        return ToolProposalBroker(permissions: PermissionBroker(registry: registry, consent: FakeConsent(true)),
                                  registry: registry, memory: FakeMemoryIndex(), goals: RecordingGoalSink(), lessons: sink)
    }

    private func propose(_ broker: ToolProposalBroker, id: String = "lesson-1", text: String = "Annual pricing",
                         kind: String = "decision") async throws -> [String: JSONValue] {
        try await broker.propose(params: ["toolCallId": .string(id), "name": .string("memory.note.propose"),
                                          "arguments": .object(["kind": .string(kind), "text": .string(text),
                                                                "sourceRefs": .array([.string("note:1")])])])
    }

    @Test func lessonProposalsAreQueuedForThePerson() async throws {
        let sink = RecordingLessonSink()
        let broker = lessonBroker(sink: sink)
        #expect(try await propose(broker)["status"] == .string("awaiting_approval"))
        #expect(try await propose(broker, id: "lesson-2")["status"] == .string("deduplicated"))
        #expect(await sink.received == [RuntimeLessonProposal(kind: .decision, text: "Annual pricing", sourceRefs: ["note:1"])])
    }

    @Test func invalidOrUnservedLessonsAreDenied() async throws {
        let broker = lessonBroker(sink: RecordingLessonSink())
        let tooLong = try await propose(broker, text: String(repeating: "a", count: 501))
        #expect(tooLong["status"] == .string("denied"))
        #expect(try await propose(broker, kind: "rule")["status"] == .string("denied"))
        let noSink = try await propose(lessonBroker(sink: nil))
        guard case .object(let output)? = noSink["output"] else { Issue.record("no output"); return }
        #expect(noSink["status"] == .string("denied") && output["reason"] == .string("no_executor"))
    }

    @Test func memoryPromoteStaysHumanOnly() async {
        let names = Set(await PermissionBroker(registry: ToolRegistry(), consent: FakeConsent(true)).proposableTools().map(\.name))
        #expect(names.contains("memory.note.propose") && !names.contains("memory.promote"))
    }

    @Test func transcriptAsksForTheCardAndKeepsIt() throws {
        var transcript = ConversationTranscript()
        let request = transcript.ask("What did we decide?")
        #expect(request.metadata?.supervision == .card)
        let card = RuntimeReasoningCard(basedOn: [.init(sourceIndex: 1, memoryTier: .semantic)], assumptions: [],
                                        confidence: .high, openQuestions: [], nextStep: "Email Sam")
        var response = RuntimeModelResponse(requestId: "r", content: "Annual [1].", structuredOutput: nil, toolCalls: [],
                                            finishReason: .stop, usage: RuntimeUsage(inputTokens: 1, outputTokens: 1, cacheReadTokens: nil, cacheWriteTokens: nil),
                                            provider: "fake", model: "fake-1")
        response.card = card
        transcript.apply(.done(response))
        #expect(transcript.turns.last?.card == card && transcript.turns.last?.state == .complete)
    }
}
