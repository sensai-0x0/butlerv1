import ButlerCore
@testable import ButlerIntelligenceHost
import Foundation
import Testing

/// The runtime is untrusted (security review M1, M2, L3, L4, L6). These tests play a compromised
/// runtime by writing frames straight into the host's transport.
@Suite struct RuntimeUntrustedPeerTests {
    static let tools = [RuntimeToolDefinition(name: "notes.search_notes", description: "Search", inputSchema: ["type": .string("object")])]
    static let schema: [String: JSONValue] = [
        "type": .string("object"), "required": .array([.string("title")]),
        "properties": .object(["title": .object(["type": .string("string")])]),
    ]

    static func response(requestId: String = "req-1", toolCalls: [JSONValue] = [], structured: JSONValue = .null,
                         finish: String = "stop") -> [String: JSONValue] {
        ["requestId": .string(requestId), "content": .string("x"), "structuredOutput": structured,
         "toolCalls": .array(toolCalls), "finishReason": .string(finish),
         "usage": .object(["inputTokens": .int(1), "outputTokens": .int(1)]), "provider": .string("fake"), "model": .string("m")]
    }

    static func decode(_ fields: [String: JSONValue]) throws -> RuntimeModelResponse {
        try RuntimeEnvelopeCodec.decodeResult(RuntimeModelResponse.self, from: fields)
    }

    // MARK: M1 validation

    @Test func acceptsAMatchingResponse() throws {
        let request = RuntimeModelRequest(requestId: "req-1", modelProfile: "chat.default", messages: [.user("hi")], tools: Self.tools)
        let call: JSONValue = .object(["id": .string("t1"), "name": .string("notes.search_notes"), "arguments": .object([:])])
        try RuntimeResponseValidator.validate(Self.decode(Self.response(toolCalls: [call], finish: "tool_use")), for: request)
    }

    @Test(arguments: [
        ("wrong request id", response(requestId: "someone-else")),
        ("unoffered tool", response(toolCalls: [.object(["id": .string("t"), "name": .string("memory.promote"), "arguments": .object([:])])], finish: "tool_use")),
        ("malformed tool name", response(toolCalls: [.object(["id": .string("t"), "name": .string("Notes.Search"), "arguments": .object([:])])], finish: "tool_use")),
        ("tools on truncation", response(toolCalls: [.object(["id": .string("t"), "name": .string("notes.search_notes"), "arguments": .object([:])])], finish: "length")),
        ("unrequested structured output", response(structured: .object(["title": .string("x")]))),
    ])
    func rejectsResponsesThatDoNotMatchTheRequest(label: String, fields: [String: JSONValue]) throws {
        let request = RuntimeModelRequest(requestId: "req-1", modelProfile: "chat.default", messages: [.user("hi")], tools: Self.tools)
        #expect(throws: RuntimeHostError.self, "\(label)") { try RuntimeResponseValidator.validate(Self.decode(fields), for: request) }
    }

    @Test func structuredOutputIsValidatedAgainstTheSchemaInSwift() throws {
        let request = RuntimeModelRequest(requestId: "req-1", modelProfile: "extract.structured", messages: [.user("hi")],
                                          responseSchema: Self.schema)
        try RuntimeResponseValidator.validate(Self.decode(Self.response(structured: .object(["title": .string("ok")]))), for: request)
        #expect(throws: RuntimeHostError.self) {
            try RuntimeResponseValidator.validate(Self.decode(Self.response(structured: .object(["title": .int(3)]))), for: request)
        }
        #expect(throws: RuntimeHostError.self) {
            try RuntimeResponseValidator.validate(Self.decode(Self.response()), for: request)  // missing
        }
        try RuntimeResponseValidator.validate(Self.decode(Self.response(finish: "refusal")), for: request)
    }

    @Test func spoofedStreamResultFailsTheStream() async throws {
        var script = ScriptedRuntime.Script()
        script.silent = true
        let (connection, runtime, transport) = await makeConnection(script)
        let stream = await connection.stream(sampleRequest, timeout: .seconds(5))
        let result = Task { await collect(stream) }
        #expect(await eventually { await !runtime.methods().isEmpty })
        let streamID = try #require(await runtime.lastRequestID())
        try transport.deliver(RuntimeEnvelopeCodec.result(inReplyTo: streamID, result: ["response": .object(Self.response(requestId: "other"))]))
        let (_, error) = await result.value
        guard case .protocolViolation? = error as? RuntimeHostError else { Issue.record("expected protocol violation"); return }
    }

    @Test func unofferedToolDeltaAbortsTheStreamAndCancelsRemotely() async throws {
        var script = ScriptedRuntime.Script()
        script.silent = true
        let (connection, runtime, transport) = await makeConnection(script)
        let result = Task { await collect(await connection.stream(sampleRequest, timeout: .seconds(5))) }
        #expect(await eventually { await !runtime.methods().isEmpty })
        let streamID = try #require(await runtime.lastRequestID())
        try transport.deliver(.object(["protocolVersion": .int(1), "id": .string("e1"), "inReplyTo": .string(streamID),
            "event": .object(["type": .string("tool_call_delta"), "toolCallId": .string("t"), "name": .string("shell.exec"),
                              "argumentsDelta": .string("{}")])]))
        let (_, error) = await result.value
        guard case .protocolViolation? = error as? RuntimeHostError else { Issue.record("expected protocol violation"); return }
        #expect(await eventually { await runtime.cancelTargets() == [streamID] })
    }

    @Test func runtimeErrorTextIsClampedAndStripped() throws {
        let body = Data(#"{"protocolVersion":1,"id":"x","inReplyTo":"r","error":{"code":"internal","message":"\#(String(repeating: "A", count: 900))\u0007\n","retryable":false,"retryAfterMs":99999999}}"#.utf8)
        guard case .error(_, _, let payload) = try RuntimeEnvelopeCodec.decode(body) else { Issue.record("not an error frame"); return }
        #expect(payload.message.count == 500 && payload.message.allSatisfy { $0 == "A" })
        #expect(payload.retryAfterMs == 3_600_000)
    }

    // MARK: M2 bounds

    @Test func hostRequestsBeforeHelloAndWithoutAPendingCallAreRefused() async throws {
        struct Grants: RuntimeHostHandler {
            func handle(method: RuntimeMethod, params: [String: JSONValue]) async throws -> [String: JSONValue] {
                ["provider": .string("anthropic"), "secret": .string("placeholder")]
            }
        }
        let (connection, runtime, transport) = await makeConnection(host: Grants())
        let ask = RuntimeEnvelopeCodec.request(id: "early", method: .credentialsGet, params: ["provider": .string("anthropic")])
        try transport.deliver(ask)
        #expect(await eventually { await runtime.hostReplies.count == 1 })
        _ = try await connection.hello(hostVersion: "t", timeout: .seconds(2))
        try transport.deliver(RuntimeEnvelopeCodec.request(id: "idle", method: .credentialsGet, params: ["provider": .string("anthropic")]))
        #expect(await eventually { await runtime.hostReplies.count == 2 })
        let codes = await runtime.hostReplies.compactMap { frame -> RuntimeErrorCode? in
            if case .error(_, _, let error) = frame { return error.code } else { return nil }
        }
        #expect(codes == [.invalidRequest, .policyDenied])
    }

    @Test func concurrentHostRequestsAreCapped() async throws {
        struct Slow: RuntimeHostHandler {
            func handle(method: RuntimeMethod, params: [String: JSONValue]) async throws -> [String: JSONValue] {
                try await Task.sleep(for: .milliseconds(300))
                return ["items": .array([])]
            }
        }
        let (connection, runtime, transport) = await makeConnection(host: Slow())
        _ = try await connection.hello(hostVersion: "t", timeout: .seconds(2))
        for i in 0..<8 {
            try transport.deliver(RuntimeEnvelopeCodec.request(id: "m\(i)", method: .memorySearch,
                                                               params: ["query": .string("q"), "limit": .int(1)]))
        }
        #expect(await eventually(timeout: .seconds(3)) { await runtime.hostReplies.count == 8 })
        let limited = await runtime.hostReplies.filter { frame in
            if case .error(_, _, let error) = frame { return error.code == .providerRateLimited } else { return false }
        }
        #expect(limited.count == 8 - RuntimeConnection.maxConcurrentHostRequests)
    }

    @Test func eventFloodFailsTheStream() async throws {
        var script = ScriptedRuntime.Script()
        script.streamWords = (0..<20).map { "w\($0)" }
        let (connection, runtime, _) = await makeConnection(script, eventLimit: 5)
        let (events, error) = await collect(await connection.stream(sampleRequest, timeout: .seconds(5)))
        #expect(events.count == 5)
        guard case .protocolViolation? = error as? RuntimeHostError else { Issue.record("expected protocol violation"); return }
        #expect(await eventually { await runtime.cancelTargets().count == 1 })
    }

    // MARK: L4, L6, audit throttle

    @Test func tracingGrantFollowsTheLaunchConfiguration() async throws {
        let store = FakeSecretStore(["butler.dev.langsmith.key": "placeholder"])
        let untraced = CredentialBroker(activeProvider: "anthropic", launch: testConfiguration, store: store, consent: FakeConsent(true))
        #expect(!untraced.devTracingEnabled)
        let traced = RuntimeLaunchConfiguration.developmentUV(
            uvExecutable: URL(fileURLWithPath: "/opt/uv"), intelligencePackage: URL(fileURLWithPath: "/repo"), provider: "anthropic",
            hostVersion: "1", tracing: LangSmithTracingOptions(project: "p"))
        let broker = CredentialBroker(activeProvider: "anthropic", launch: traced, store: store, consent: FakeConsent(true))
        #expect(broker.devTracingEnabled)  // DEBUG test build; release builds drop tracing at compile time
    }

    @Test func permissionBrokerIsAnAllowListIntersectedWithTheRegistry() async throws {
        let broker = PermissionBroker(registry: ToolRegistry(), consent: FakeConsent(true))
        let names = Set(await broker.proposableTools().map(\.name))
        #expect(names.isSubset(of: PermissionBroker.modelProposable))
        #expect(!names.contains("web.open_url") && !names.contains("memory.promote"))
        let extra = ToolRegistry(tools: ToolRegistry.canonicalV1Tools() + [
            ToolRegistry.canonicalV1Tools()[0].renamed("shell.run"), ToolRegistry.canonicalV1Tools()[0].renamed("database.drop_table"),
        ])
        let withExtra = Set(await PermissionBroker(registry: extra, consent: FakeConsent(true)).proposableTools().map(\.name))
        #expect(withExtra == names)  // unknown tools are never offered (fail closed)
    }

    @Test func repeatedAuditRecordsAreCollapsed() async throws {
        let audit = RecordingAudit()
        let broker = CredentialBroker(activeProvider: "anthropic", store: FakeSecretStore([:]), consent: FakeConsent(false), audit: audit)
        for _ in 0..<50 { _ = try? await broker.credentials(params: ["provider": .string("anthropic")]) }
        #expect(await audit.summaries() == ["provider=anthropic outcome=denied"])
    }
}

extension ToolMetadata {
    func renamed(_ name: String) -> ToolMetadata {
        var copy = self
        copy.name = name
        return copy
    }
}

extension ScriptedRuntime {
    func lastRequestID() -> String? { lastID }
}
