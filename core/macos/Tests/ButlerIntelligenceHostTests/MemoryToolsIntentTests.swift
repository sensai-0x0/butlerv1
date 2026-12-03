import ButlerCore
@testable import ButlerIntelligenceHost
import Foundation
import Testing

struct FakeMemoryIndex: MemoryIndexPort {
    var hits: [MemoryHit] = [
        MemoryHit(id: "m1", title: "Pricing", snippet: "We chose annual pricing.", sourceRef: "note:aa", sensitive: false),
        MemoryHit(id: "m2", title: "HR", snippet: "salary details", sourceRef: "note:bb", sensitive: true),
    ]
    func search(query: String, limit: Int) async throws -> [MemoryHit] { Array(hits.prefix(limit)) }
}

actor RecordingGoalSink: SuggestedGoalProposalSink {
    private(set) var received: [String] = []
    func propose(_ blueprint: SuggestedGoalBlueprint, proposalID: String) async -> SuggestedGoalProposalOutcome {
        if received.contains(proposalID) { return .duplicate }
        received.append(proposalID)
        return .queued(proposalID: proposalID)
    }
}

private func code(_ error: Error) -> RuntimeErrorCode? {
    if case RuntimeHostError.runtime(let payload) = error { payload.code } else { nil }
}

private let blueprintArgs: [String: JSONValue] = [
    "title": .string("Plan launch"), "objective": .string("Ship the launch plan."),
    "steps": .array([
        .object(["id": .string("draft"), "title": .string("Draft it"), "kind": .string("assisted"), "dependsOn": .array([])]),
        .object(["id": .string("send"), "title": .string("Send it"), "kind": .string("manual"), "dependsOn": .array([.string("draft")])]),
    ]),
]

@Suite struct MemorySearchBrokerTests {
    @Test func returnsBoundedItemsOnlyWithConsent() async throws {
        let on = MemorySearchBroker(index: FakeMemoryIndex(), consent: FakeConsent(true))
        let result = try await on.search(params: ["query": .string("pricing"), "limit": .int(5)])
        guard case .array(let items)? = result["items"], case .object(let first)? = items.first else { Issue.record("no items"); return }
        #expect(items.count == 2)
        #expect(first["sourceRef"] == .string("note:aa") && first["sensitivity"] == .string("normal"))
        let off = MemorySearchBroker(index: FakeMemoryIndex(), consent: FakeConsent(false))
        do { _ = try await off.search(params: ["query": .string("x"), "limit": .int(1)]); Issue.record("expected refusal") }
        catch { #expect(code(error) == .policyDenied) }
        for bad in [["query": JSONValue.string(""), "limit": .int(1)], ["query": .string("x"), "limit": .int(99)], [:]] {
            do { _ = try await on.search(params: bad); Issue.record("expected invalid") }
            catch { #expect(code(error) == .invalidRequest) }
        }
    }
}

@Suite struct ToolProposalBrokerTests {
    func broker(consent: Bool = true) -> (ToolProposalBroker, RecordingGoalSink) {
        let sink = RecordingGoalSink()
        let registry = ToolRegistry()
        return (ToolProposalBroker(permissions: PermissionBroker(registry: registry, consent: FakeConsent(consent)),
                                   registry: registry, memory: FakeMemoryIndex(), goals: sink), sink)
    }

    func status(_ result: [String: JSONValue]) -> String? { result["status"]?.stringValue }
    func reason(_ result: [String: JSONValue]) -> String? {
        if case .object(let output)? = result["output"] { output["reason"]?.stringValue } else { nil }
    }

    @Test func memorySearchExecutesAndFiltersSensitiveItems() async throws {
        let (broker, _) = broker()
        let result = try await broker.propose(params: ["toolCallId": .string("t1"), "name": .string("memory.search"),
                                                       "arguments": .object(["query": .string("pricing")])])
        #expect(status(result) == "executed")
        guard case .object(let output)? = result["output"], case .array(let items)? = output["items"] else { Issue.record("no output"); return }
        #expect(items.count == 1)
    }

    @Test func goalsCreateQueuesForApprovalAndIsIdempotent() async throws {
        let (broker, sink) = broker()
        let params: [String: JSONValue] = ["toolCallId": .string("g1"), "name": .string("goals.create"), "arguments": .object(blueprintArgs)]
        #expect(status(try await broker.propose(params: params)) == "awaiting_approval")
        #expect(status(try await broker.propose(params: params)) == "deduplicated")
        #expect(await sink.received == ["g1"])
    }

    @Test func refusesUnlistedToolsBadArgumentsAndBadBlueprints() async throws {
        let (broker, sink) = broker()
        for (name, args, why) in [
            ("memory.promote", [String: JSONValue](), "not_allowed"),
            ("web.open_url", ["url": JSONValue.string("https://x")], "not_allowed"),
            ("memory.search", [:], "invalid_arguments"),
            ("goals.create", ["title": .string("t"), "objective": .string("o"), "steps": .array([.object(["id": .string("A B")])])], "invalid_blueprint"),
        ] {
            let result = try await broker.propose(params: ["toolCallId": .string("x"), "name": .string(name), "arguments": .object(args)])
            #expect(status(result) == "denied" && reason(result) == why, "\(name)")
        }
        let (noConsent, _) = self.broker(consent: false)
        let denied = try await noConsent.propose(params: ["toolCallId": .string("t"), "name": .string("memory.search"),
                                                          "arguments": .object(["query": .string("q")])])
        #expect(status(denied) == "denied")
        #expect(await sink.received.isEmpty)
        await #expect(throws: RuntimeHostError.self) { _ = try await broker.propose(params: ["name": .string("memory.search")]) }
    }

    @Test func allowListIsExactlyTheToolsWithExecutors() async {
        let names = Set(await PermissionBroker(registry: ToolRegistry(), consent: FakeConsent(true)).proposableTools().map(\.name))
        #expect(names == ["memory.search", "goals.create", "memory.note.propose"])
    }

    @Test func routerAdvertisesOnlyWhatItServes() async throws {
        let credentials = CredentialBroker(activeProvider: "anthropic", store: FakeSecretStore([:]), consent: FakeConsent(true))
        #expect(RuntimeHostRouter(credentials: credentials).features.isEmpty)
        let (tools, _) = broker()
        let full = RuntimeHostRouter(credentials: credentials,
                                     memory: MemorySearchBroker(index: FakeMemoryIndex(), consent: FakeConsent(true)), tools: tools)
        #expect(full.features == ["memory.search", "tool.propose"])
        let result = try await full.handle(method: .memorySearch, params: ["query": .string("p"), "limit": .int(1)])
        #expect(result["items"] != nil)
    }
}

@Suite struct IntentAndPlannerTests {
    @Test func intentFallsBackToQuestionWhenTheModelDoesNotReturnStructure() async {
        let (connection, _, _) = await makeConnection()  // scripted runtime returns plain text, no structure
        #expect(await IntentInterpreter { connection }.interpret("plan my launch") == .question)
        #expect(await IntentInterpreter { throw RuntimeHostError.notRunning }.interpret("x") == .question)
    }

    @Test func plannerRejectsMissingStructure() async {
        let (connection, _, _) = await makeConnection()
        await #expect(throws: (any Error).self) { _ = try await SuggestedGoalPlanner { connection }.propose(goal: "launch") }
    }

    @Test func helloAdvertisesHostFeatures() async throws {
        let (connection, runtime, _) = await makeConnection()
        _ = try await connection.hello(hostVersion: "t", timeout: .seconds(2), features: ["memory.search"])
        let params = await runtime.received.first?.params
        #expect(params?["hostFeatures"] == .array([.string("memory.search")]))
    }

    @Test func transcriptCarriesSourcesTierAndTools() {
        var transcript = ConversationTranscript()
        let tools = [RuntimeToolDefinition(name: "memory.search", description: "d", inputSchema: ["type": .string("object")])]
        let request = transcript.ask("hi", tools: tools)
        #expect(request.tools == tools)
        var response = ConversationTranscriptTests.done("hello")
        response.sources = [RuntimeSourceRef(id: "m1", sourceRef: "note:aa", title: "Pricing")]
        response.tier = "fast"
        transcript.apply(.done(response))
        #expect(transcript.turns.last?.sources.first?.title == "Pricing" && transcript.turns.last?.tier == "fast")
    }
}
