import ButlerCore
import CryptoKit
@testable import ButlerIntelligenceHost
import Foundation
import Testing

/// Supervisor S5 on the Swift side: the host handler, the client's callbacks, and a full reflection through the
/// real Supervisor and the real runtime (fake provider).
enum ReflectionFixtures {
    static func failingTrace(_ n: Int, session: String = "sess-raw-9") -> RuntimeCallTrace {
        RuntimeCallTrace(
            method: "stream", profile: "chat.default", requestId: "req-\(n)", sessionId: session, provider: "anthropic",
            model: "claude-haiku-5-5", tier: "fast", promptVersion: "chat-v1", toolRounds: 0, sourceCount: 0,
            contextRefCount: 0, inputTokens: 10, outputTokens: 0, costMicrosUSD: nil, latencyMs: 30_000, firstEventMs: nil,
            outcome: .timeout, errorCode: "timeout")
    }

    /// Two failed calls and two retries in one session: enough for the Supervisor to call it due.
    static func failingSession(_ factory: SupervisorEventFactory, session: String = "sess-raw-9") throws -> [SupervisorEvent] {
        try factory.events(for: failingTrace(1, session: session)) + factory.events(for: failingTrace(2, session: session))
            + [try factory.correction(.retry, sessionID: session, requestID: nil, tier: "fast"),
               try factory.correction(.retry, sessionID: session, requestID: nil, tier: "fast")]
    }

    static func stepping() -> SupervisorEventFactory {
        let clock = SteppingDate()
        return SupervisorEventFactory(workspaceID: "ws-test", reference: SupervisorFixtures.factory.reference,
                                      now: { clock.next() })
    }

    static let emptyOutput: JSONValue = .object(Dictionary(uniqueKeysWithValues:
        ["observations", "outcomes", "failures", "corrections", "uncertainties", "candidate_lessons"].map { ($0, JSONValue.array([])) }))
}

/// Distinct, increasing event times (the store orders by them), starting at a fixed instant.
final class SteppingDate: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_800_000_000)
    func next() -> Date { lock.withLock { current = current.addingTimeInterval(1); return current } }
}

@Suite struct SupervisorApprovalKeyTests {
    /// The same vector pins `butler_supervisor.domain.governance.signing_key_id` in Python.
    @Test func keyIDIsSHA256OfTheRawPublicKey() {
        #expect(SupervisorApprovalKey.keyID(publicKey: Data(repeating: 2, count: 32))
                == "75877bb41d393b5fb8455ce60ecd8dda001d06316496b14dfa7f895656eeca4a")
    }
}

@Suite struct SupervisorHostHandlerTests {
    static let refusing = SupervisorHostHandler(connection: { throw RuntimeHostError.protocolViolation("must not be called") })

    @Test func refusesAnythingButBoundedSuperviseCalls() async {
        let evidence: JSONValue = .object(["events": .array([])])
        let schema: JSONValue = .object(["type": .string("object")])
        func code(_ method: String, _ params: [String: JSONValue]) async -> SupervisorProtocolError.Code? {
            if case .failure(let error) = await Self.refusing.handle(method: method, params: params) { return error.code }
            return nil
        }
        #expect(await code("host.approval.request", [:]) == .notAllowed)
        #expect(await code("host.model.generate", ["profile": .string("chat.default"), "evidence": evidence,
                                                   "response_schema": schema]) == .invalidRequest)
        let huge: JSONValue = .object(["blob": .string(String(repeating: "x", count: 70_000))])
        #expect(await code("host.model.generate", ["profile": .string("supervise.reflect"), "evidence": huge,
                                                   "response_schema": schema]) == .invalidRequest)
        #expect(await code("host.model.generate", ["profile": .string("supervise.reflect"), "evidence": evidence,
                                                   "response_schema": schema]) == .notAllowed)  // the call itself failed
    }
}

@Suite struct SupervisorClientCallbackTests {
    func next(_ transport: InMemoryTransport) async throws -> [String: JSONValue] {
        var iterator = transport.sentToRuntime.makeAsyncIterator()
        let body = try #require(await iterator.next())
        guard case .object(let object) = try JSONDecoder().decode(JSONValue.self, from: body) else { throw CancellationError() }
        return object
    }

    func hostRequest(_ id: String) -> JSONValue {
        .object(["protocol_version": .int(1), "id": .string(id), "method": .string("host.model.generate"),
                 "params": .object(["profile": .string("supervise.reflect"), "evidence": .object([:]),
                                    "response_schema": .object([:])])])
    }

    @Test func answersTheSupervisorsCallsThroughTheHandler() async throws {
        let transport = InMemoryTransport()
        let client = SupervisorClient(transport: transport, hostHandler: { method, _ in
            .success(["output": ReflectionFixtures.emptyOutput, "echo": .string(method)])
        })
        await client.start()
        try transport.deliver(hostRequest("h-1"))
        let reply = try await next(transport)
        #expect(reply["in_reply_to"] == .string("h-1"))
        guard case .object(let result)? = reply["result"] else { Issue.record("no result"); return }
        #expect(result["echo"] == .string("host.model.generate"))

        let bare = InMemoryTransport()
        let refusing = SupervisorClient(transport: bare)
        await refusing.start()
        try bare.deliver(hostRequest("h-2"))
        let refusal = try await next(bare)
        guard case .object(let error)? = refusal["error"] else { Issue.record("no error"); return }
        #expect(error["code"] == .string("not_allowed"))
    }

    @Test func readsReflectAndDueSessions() async throws {
        let transport = InMemoryTransport()
        let client = SupervisorClient(transport: transport)
        await client.start()
        let reflect = Task { try await client.reflect(session: "sess-1") }
        _ = try await next(transport)
        try transport.deliver(.object(["protocol_version": .int(1), "id": .string("s"), "in_reply_to": .string("b-1"),
                                       "result": .object(["deferred_reason": .string("interval")])]))
        #expect(try await reflect.value == .deferred("interval"))
        let event = try SupervisorFixtures.factory.goalDecided("approved", stepCount: 1, goalID: "g")
        let ingest = Task { try await client.ingest([event]) }
        _ = try await next(transport)
        try transport.deliver(.object(["protocol_version": .int(1), "id": .string("s2"), "in_reply_to": .string("b-2"),
                                       "result": .object(["accepted": .int(1), "duplicates": .int(0), "dead_lettered": .int(0),
                                                          "reflect_due": .array([.string("sess-1"), .int(3)])])]))
        #expect(try await ingest.value.reflectDue == ["sess-1"])
    }
}

/// The whole loop with real processes: Swift → Supervisor (reflect) → Swift (host.model.generate) → runtime (fake
/// provider) → Swift → Supervisor, which writes a reflection and its findings.
@Suite(.enabled(if: RuntimeLaunchConfiguration.locateUV() != nil, "uv is not installed"), .serialized)
struct SupervisorReflectionIntegrationTests {
    @Test func reflectsThroughTheRealRuntime() async throws {
        let runtime = RuntimeProcessIntegrationTests().supervisor()
        try await runtime.start()
        defer { Task { await runtime.shutdown() } }
        let connection = try await runtime.activeConnection()
        let handler = SupervisorHostHandler(connection: { connection })
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("butler-s5-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let config = RuntimeLaunchConfiguration(
            executableURL: RuntimeLaunchConfiguration.locateUV()!,
            arguments: ["run", "--project", SupervisorProcessIntegrationTests.package.path, "--locked", "--quiet",
                        "butler-supervisor-serve", "--dir", dir.appendingPathComponent("store").path],
            workingDirectory: dir.appendingPathComponent("cwd"), hostVersion: "integration", helloTimeout: .seconds(120))
        let handle = try FoundationRuntimeLauncher().launch(config)
        let client = SupervisorClient(transport: handle.transport, hostHandler: { method, params in
            await handler.handle(method: method, params: params)
        })
        await client.start()
        _ = try await client.hello(storeKey: Data(repeating: 9, count: 32), approvalPublicKey: Data(repeating: 2, count: 32),
                                   workspaceID: "ws-test", mode: "reflect", policySHA256: String(repeating: "0", count: 64),
                                   hostVersion: "integration")
        let factory = ReflectionFixtures.stepping()
        let outcome = try await client.ingest(try ReflectionFixtures.failingSession(factory))
        let session = SupervisorFixtures.factory.reference("sess", "sess-raw-9")
        #expect(outcome.reflectDue == [session])
        guard case .reflected(let id) = try await client.reflect(session: session) else {
            Issue.record("the Supervisor did not reflect")
            return
        }
        #expect(id.hasPrefix("rfl-"))
        let status = try await client.status()
        #expect(status["open_findings"] == .int(2) && status["supervise_calls_today"] == .int(1))
        #expect(try await client.reflect(session: session) == .deferred("interval"))
        await client.shutdown()
        #expect(await handle.waitForExit() == 0)
    }
}

/// Known gaps after S9: Butler caps the Supervisor's model calls itself, whatever the Supervisor counts.
@Suite struct SupervisorCallBudgetTests {
    final class Clock: @unchecked Sendable {
        var date = Date(timeIntervalSince1970: 1_796_000_000)
    }

    @Test func capsCallsPerUTCDayAndResetsAtMidnight() async {
        let clock = Clock()
        let budget = SupervisorCallBudget(limit: 2, now: { clock.date })
        let first = await budget.spend(), second = await budget.spend(), third = await budget.spend()
        #expect(first && second && !third)
        clock.date += 86_400
        let nextDay = await budget.spend(), spent = await budget.spentToday
        #expect(nextDay && spent == 1)
    }

    @Test func theCountSurvivesARelaunch() async throws {
        let suite = "butler.test.budget.\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let clock = Clock()
        _ = await SupervisorCallBudget(limit: 1, persistence: .suite(suite), now: { clock.date }).spend()
        let again = await SupervisorCallBudget(limit: 1, persistence: .suite(suite), now: { clock.date }).spend()
        #expect(!again)
    }

    @Test func theCapMatchesThePinnedPolicy() throws {
        let policy = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../docs/supervisor/policy.json").standardizedFileURL
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: policy)) as? [String: Any]
        let budgets = json?["budgets"] as? [String: Any]
        #expect(budgets?["superviseCallsPerDay"] as? Int == SupervisorCallBudget.callsPerDay)
    }

    @Test func anExhaustedBudgetIsRefusedBeforeTheRuntimeIsAsked() async {
        let budget = SupervisorCallBudget(limit: 0)
        let handler = SupervisorHostHandler(connection: { throw RuntimeHostError.protocolViolation("must not be called") },
                                            budget: budget)
        let result = await handler.handle(method: "host.model.generate", params: [
            "profile": .string("supervise.reflect"), "evidence": .object([:]), "response_schema": .object([:]),
        ])
        guard case .failure(let error) = result else { Issue.record("expected a refusal"); return }
        #expect(error.code == .budgetExhausted && error.retryable)
    }
}
