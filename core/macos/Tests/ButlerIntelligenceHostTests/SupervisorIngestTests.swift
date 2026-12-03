import ButlerCore
import CryptoKit
@testable import ButlerIntelligenceHost
import Foundation
import Testing

/// Supervisor S4: shape-only event production, the stdio client, and a real-process round trip.
enum SupervisorFixtures {
    static let reflectionJSON = """
    {"v": 1, "memoryTiersQueried": ["semantic", "episodic"], "memoryTiersReturned": {"semantic": 2, "episodic": 1},
     "memoryTiersCited": ["semantic"], "missing": ["none"], "citationCoverage": "partial", "cardStatus": "ok",
     "lessonOutcome": "none"}
    """

    static func trace(reflection: Bool = true, promptVersion: String = "chat-v1") throws -> RuntimeCallTrace {
        var trace = RuntimeCallTrace(
            method: "stream", profile: "chat.default", requestId: "req-raw-1", sessionId: "sess-raw-1",
            provider: "anthropic", model: "claude-haiku-5-5", tier: "fast", promptVersion: promptVersion, toolRounds: 1,
            sourceCount: 2, contextRefCount: 0, inputTokens: 100, outputTokens: 40, costMicrosUSD: 30, latencyMs: 812,
            firstEventMs: 120, outcome: .ok, errorCode: nil)
        if reflection {
            trace.reflection = try JSONDecoder().decode(RuntimeTurnReflection.self, from: Data(reflectionJSON.utf8))
        }
        trace.bundleVersion = String(repeating: "a", count: 64)
        return trace
    }

    static let factory = SupervisorEventFactory(
        workspaceID: "ws-test",
        reference: { prefix, raw in "\(prefix)-" + SHA256.hash(data: Data("k|\(prefix)|\(raw)".utf8)).prefix(16)
            .map { String(format: "%02x", $0) }.joined() },
        now: { Date(timeIntervalSince1970: 1_800_000_000) })
}

@Suite struct SupervisorEventFactoryTests {
    @Test func modelCallAndReflectionAreLinkedAndShapeOnly() throws {
        let events = try SupervisorFixtures.factory.events(for: try SupervisorFixtures.trace())
        #expect(events.count == 2)
        #expect(events[1].causationId == events[0].eventId)
        #expect(events[0].correlationId == events[1].correlationId)
        #expect(events.allSatisfy { $0.hashIsValid })
        let encoded = String(decoding: try SupervisorCanonical.encoder().encode(events), as: UTF8.self)
        #expect(!encoded.contains("req-raw-1") && !encoded.contains("sess-raw-1"))  // only keyed references
        #expect(encoded.contains("\"model.call\"") && encoded.contains("\"turn.reflection\""))
    }

    @Test func invalidOptionalFieldsAreDroppedNotFatal() throws {
        let events = try SupervisorFixtures.factory.events(for: try SupervisorFixtures.trace(reflection: false,
                                                                                            promptVersion: "Free Text!"))
        #expect(events.count == 1)
        let encoded = String(decoding: try SupervisorCanonical.encoder().encode(events[0]), as: UTF8.self)
        #expect(!encoded.contains("Free Text"))
    }

    @Test func peopleActionsCarryOnlyShape() throws {
        let factory = SupervisorFixtures.factory
        let correction = try factory.correction(.retry, sessionID: "s", requestID: nil, tier: "fast")
        let lesson = try factory.lessonDecided("declined", kind: .lesson, textLength: 9_999, lessonID: "l-1")
        let goal = try factory.goalDecided("approved", stepCount: 99, goalID: "g-1")
        #expect([correction, lesson, goal].allSatisfy { $0.actorType == "person" && $0.hashIsValid })
        let encoded = String(decoding: try SupervisorCanonical.encoder().encode([lesson, goal]), as: UTF8.self)
        #expect(encoded.contains("\"text_length\":500") && encoded.contains("\"step_count\":32"))
    }
}

@Suite struct SupervisorHostCallTests {
    static func hit(_ tier: MemoryTier, sensitive: Bool = false) -> MemoryHit {
        MemoryHit(id: "m", title: "t", snippet: "s", sourceRef: "note:1", sensitive: sensitive, memoryTier: tier)
    }

    @Test func memorySearchCountsTiersAndSensitiveHits() throws {
        let payload = SupervisorEventFactory.memorySearch(
            origin: "context", requested: [.semantic, .episodic],
            hits: [Self.hit(.semantic), Self.hit(.semantic, sensitive: true), Self.hit(.episodic)])
        guard case .memorySearch(let search) = payload else { Issue.record("wrong payload"); return }
        #expect(search.tiersRequested == [.episodic, .semantic])
        #expect(search.returned == SupervisorTiersReturned(episodic: 1, semantic: 2) && search.sensitiveDropped == 1)
    }

    @Test func toolProposalStatusesAreNormalised() {
        func status(_ tool: String, _ status: String, _ reason: String?) -> String? {
            guard case .toolProposal(let p)? = SupervisorEventFactory.toolProposal(tool: tool, status: status, reason: reason)
            else { return nil }
            return p.status
        }
        #expect(status("memory.search", "executed", nil) == "executed")
        #expect(status("goals.create", "denied", "not_allowed") == "not_allowed")
        #expect(status("goals.create", "denied", "invalid_blueprint") == "denied")
        #expect(status("Shell Exec", "denied", nil) == nil)  // a name the contract cannot carry
    }
}

/// Host calls name the model request they serve, so their events join that turn (S4 follow-up).
@Suite struct SupervisorHostCallTurnTests {
    actor Seen {
        var calls: [(String, String?)] = []
        func add(_ type: String, _ id: String?) { calls.append((type, id)) }
    }

    @Test func brokersForwardTheRequestID() async throws {
        let seen = Seen()
        let observe: SupervisorObserver = { payload, id in await seen.add(payload.eventType, id) }
        let memory = MemorySearchBroker(index: FakeMemoryIndex(), consent: FakeConsent(true), observe: observe)
        _ = try await memory.search(params: ["query": .string("q"), "limit": .int(2), "requestId": .string("req-7")])
        _ = try await memory.search(params: ["query": .string("q"), "limit": .int(2)])
        await #expect(throws: RuntimeHostError.self) {
            try await memory.search(params: ["query": .string("q"), "limit": .int(2), "requestId": .string("")])
        }
        let registry = ToolRegistry()
        let tools = ToolProposalBroker(permissions: PermissionBroker(registry: registry, consent: FakeConsent(true)),
                                       registry: registry, memory: FakeMemoryIndex(), goals: RecordingGoalSink(),
                                       observe: observe)
        _ = try await tools.propose(params: ["toolCallId": .string("t1"), "name": .string("memory.search"),
                                            "arguments": .object(["query": .string("q")]), "requestId": .string("req-7")])
        let calls = await seen.calls
        #expect(calls.map(\.0) == ["memory.search", "memory.search", "memory.search", "tool.proposal"])
        #expect(calls.map(\.1) == ["req-7", nil, "req-7", "req-7"])
    }

    @Test func observationsJoinTheTurnOfTheirModelCall() throws {
        let factory = SupervisorFixtures.factory
        let call = try factory.events(for: try SupervisorFixtures.trace(reflection: false))[0]
        let search = SupervisorEventFactory.memorySearch(origin: "context", requested: nil, hits: [])
        let joined = try factory.observation(search, requestID: "req-raw-1")
        #expect(joined.correlationId == call.correlationId)
        #expect(joined.objects.contains(SupervisorObjectRef(.turn, call.correlationId)))
        let alone = try factory.observation(search)
        #expect(alone.correlationId != call.correlationId && alone.objects.isEmpty)
    }
}

@Suite struct SupervisorClientTests {
    func reply(_ transport: InMemoryTransport, to id: String, result: JSONValue? = nil, error: (String, String)? = nil) throws {
        var frame: [String: JSONValue] = ["protocol_version": .int(1), "id": .string("s-\(id)"), "in_reply_to": .string(id)]
        if let result { frame["result"] = result }
        if let error {
            frame["error"] = .object(["code": .string(error.0), "message": .string(error.1), "retryable": .bool(false)])
        }
        try transport.deliver(.object(frame))
    }

    func nextRequest(_ transport: InMemoryTransport) async throws -> [String: JSONValue] {
        var iterator = transport.sentToRuntime.makeAsyncIterator()
        let body = try #require(await iterator.next())
        guard case .object(let object) = try JSONDecoder().decode(JSONValue.self, from: body) else { throw CancellationError() }
        return object
    }

    @Test func matchesRepliesAndSurfacesRefusals() async throws {
        let transport = InMemoryTransport()
        let client = SupervisorClient(transport: transport)
        await client.start()
        let status = Task { try await client.status() }
        let request = try await nextRequest(transport)
        #expect(request["method"] == .string("supervisor.status"))
        try transport.deliver(.string("not an envelope"))  // ignored
        try reply(transport, to: "unknown", result: .object([:]))  // ignored
        try reply(transport, to: "b-1", result: .object(["events": .int(3)]))
        #expect(try await status.value["events"] == .int(3))

        let event = try SupervisorFixtures.factory.goalDecided("approved", stepCount: 1, goalID: "g")
        let refused = Task { try await client.ingest([event]) }
        _ = try await nextRequest(transport)
        try reply(transport, to: "b-2", error: ("store_error", "nope"))
        await #expect(throws: SupervisorClientError.refused(code: "store_error", message: "nope")) { try await refused.value }
    }

    @Test func lostConnectionFailsPendingCalls() async throws {
        let transport = InMemoryTransport()
        let client = SupervisorClient(transport: transport)
        await client.start()
        let status = Task { try await client.status() }
        _ = try await nextRequest(transport)
        transport.finish()
        await #expect(throws: SupervisorClientError.connectionLost) { try await status.value }
        await #expect(throws: SupervisorClientError.connectionLost) { try await client.status() }
    }

    @Test func ingestRejectsInconsistentCounts() async throws {
        let transport = InMemoryTransport()
        let client = SupervisorClient(transport: transport)
        await client.start()
        let event = try SupervisorFixtures.factory.goalDecided("approved", stepCount: 1, goalID: "g")
        let outcome = Task { try await client.ingest([event]) }
        _ = try await nextRequest(transport)
        try reply(transport, to: "b-1", result: .object(["accepted": .int(5), "duplicates": .int(0), "dead_lettered": .int(0)]))
        await #expect(throws: SupervisorClientError.protocolViolation("ingest result")) { try await outcome.value }
    }
}

/// The real Python Supervisor through uv: hello, ingest of Swift-built events (cross-language hash parity), status.
@Suite(.enabled(if: RuntimeLaunchConfiguration.locateUV() != nil, "uv is not installed"), .serialized)
struct SupervisorProcessIntegrationTests {
    static let package = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("intelligence/supervisor")

    @Test func swiftEventsAreAcceptedByTheRealSupervisor() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("butler-sup-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let config = RuntimeLaunchConfiguration(
            executableURL: RuntimeLaunchConfiguration.locateUV()!,
            arguments: ["run", "--project", Self.package.path, "--locked", "--quiet", "butler-supervisor-serve",
                        "--dir", dir.appendingPathComponent("store").path],
            workingDirectory: dir.appendingPathComponent("cwd"), hostVersion: "integration", helloTimeout: .seconds(120))
        let handle = try FoundationRuntimeLauncher().launch(config)
        let client = SupervisorClient(transport: handle.transport)
        await client.start()
        let info = try await client.hello(storeKey: Data(repeating: 7, count: 32), approvalPublicKey: Data(repeating: 2, count: 32),
                                          workspaceID: "ws-test", mode: "observe", policySHA256: String(repeating: "0", count: 64),
                                          hostVersion: "integration")
        #expect(!info.storeRevision.isEmpty)
        let factory = SupervisorFixtures.factory
        let events = try factory.events(for: try SupervisorFixtures.trace())
            + [try factory.correction(.stop, sessionID: "s", requestID: "r", tier: "fast"),
               try factory.lessonDecided("approved", kind: .lesson, textLength: 12, lessonID: "l"),
               try factory.goalDecided("declined", stepCount: 3, goalID: "g"),
               try factory.observation(SupervisorEventFactory.memorySearch(
                   origin: "tool", requested: nil, hits: [SupervisorHostCallTests.hit(.procedural)])),
               try factory.observation(SupervisorEventFactory.toolProposal(tool: "goals.create", status: "awaiting_approval",
                                                                           reason: nil)!, requestID: "req-raw-1")]
        let outcome = try await client.ingest(events)
        #expect(outcome == .init(accepted: events.count, duplicates: 0, deadLettered: 0))
        #expect(try await client.ingest(events).duplicates == events.count)
        let status = try await client.status()
        #expect(status["events"] == .int(events.count) && status["dead_letters"] == .int(0))
        await client.shutdown()
        #expect(await handle.waitForExit() == 0)
    }
}
