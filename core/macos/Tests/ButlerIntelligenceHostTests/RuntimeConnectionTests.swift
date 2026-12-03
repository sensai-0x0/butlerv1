import ButlerCore
@testable import ButlerIntelligenceHost
import Foundation
import Testing

// MARK: - Framing (shared codec)

@Suite struct LengthPrefixedFrameTests {
    @Test func roundTripsAcrossArbitraryChunks() throws {
        let bodies = [Data("{\"a\":1}".utf8), Data(repeating: 0x41, count: 70_000), Data("x".utf8)]
        let stream = try bodies.reduce(into: Data()) { $0.append(try LengthPrefixedFrame.encode(body: $1)) }
        var decoder = LengthPrefixedFrameDecoder()
        var out: [Data] = []
        var index = stream.startIndex
        while index < stream.endIndex {
            let end = min(index + 777, stream.endIndex)
            out += try decoder.append(stream.subdata(in: index..<end))
            index = end
        }
        #expect(out == bodies)
        #expect(decoder.pendingByteCount == 0)
    }

    @Test func headerIsLittleEndian() throws {
        let frame = try LengthPrefixedFrame.encode(body: Data("ab".utf8))
        #expect(Array(frame.prefix(4)) == [2, 0, 0, 0])
    }

    @Test func rejectsOversizeAndEmptyFrames() throws {
        #expect(throws: LengthPrefixedFrame.FrameError.self) {
            try LengthPrefixedFrame.encode(body: Data(repeating: 0, count: LengthPrefixedFrame.maxBodyBytes + 1))
        }
        #expect(throws: LengthPrefixedFrame.FrameError.self) { try LengthPrefixedFrame.encode(body: Data()) }
        var decoder = LengthPrefixedFrameDecoder()
        var header = UInt32(LengthPrefixedFrame.maxBodyBytes + 1).littleEndian
        #expect(throws: LengthPrefixedFrame.FrameError.self) {
            _ = try decoder.append(Data(bytes: &header, count: 4))
        }
        var zero: UInt32 = 0
        var fresh = LengthPrefixedFrameDecoder()
        #expect(throws: LengthPrefixedFrame.FrameError.self) { _ = try fresh.append(Data(bytes: &zero, count: 4)) }
    }
}

// MARK: - Contract parity with shared fixtures

@Suite struct RuntimeContractFixtureTests {
    static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("shared/schemas/fixtures/runtime")

    static func files(_ kind: String) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: fixtures.appendingPathComponent(kind), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
    }

    @Test func everyValidFixtureDecodes() throws {
        let files = try Self.files("valid")
        #expect(files.count >= 10)
        for file in files {
            #expect(throws: Never.self, "\(file.lastPathComponent)") { _ = try RuntimeEnvelopeCodec.decode(Data(contentsOf: file)) }
        }
    }

    @Test(arguments: ["wrong_protocol_version", "method_and_result", "unknown_method", "result_without_in_reply_to",
                      "request_with_in_reply_to", "extra_top_level_field", "empty_id", "event_unknown_type",
                      "event_without_in_reply_to", "error_unknown_code"])
    func envelopeLevelInvalidFixturesAreRejected(name: String) throws {
        let body = try Data(contentsOf: Self.fixtures.appendingPathComponent("invalid/\(name).json"))
        #expect(throws: RuntimeFrameError.self) { _ = try RuntimeEnvelopeCodec.decode(body) }
    }

    @Test func doneEventDecodesFullResponse() throws {
        let body = try Data(contentsOf: Self.fixtures.appendingPathComponent("valid/stream_done.json"))
        guard case .event(_, _, .done(let response)) = try RuntimeEnvelopeCodec.decode(body) else {
            Issue.record("expected a done event"); return
        }
        #expect(response.finishReason == .stop)
        #expect(response.usage.outputTokens == 5)
    }

    @Test func doneEventDecodesCardReflectionAndBundle() throws {
        let body = try Data(contentsOf: Self.fixtures.appendingPathComponent("valid/stream_done_with_card.json"))
        guard case .event(_, _, .done(let response)) = try RuntimeEnvelopeCodec.decode(body) else {
            Issue.record("expected a done event"); return
        }
        let card = try #require(response.card)
        #expect(card.confidence == .medium && card.isWithinBounds)
        #expect(card.basedOn.map(\.memoryTier) == [.semantic, .working])
        #expect(response.reflection?.cardStatus == .ok && response.reflection?.memoryTiersCited == [.semantic, .working])
        #expect(response.sources?.first?.memoryTier == .semantic)
        #expect(RuntimeBundleVersion.isValid(try #require(response.bundleVersion)))
    }

    @Test(arguments: ["done_card_bad_confidence", "done_reflection_free_text", "done_source_working_tier"])
    func outOfContractSupervisionIsRejectedOrCaught(name: String) throws {
        let body = try Data(contentsOf: Self.fixtures.appendingPathComponent("invalid/\(name).json"))
        let decoded = try? RuntimeEnvelopeCodec.decode(body)
        // Decoding fails on bad enums; anything that decodes leniently must still be caught by bounds checks.
        if case .event(_, _, .done(let response))? = decoded {
            #expect(response.card?.isWithinBounds == false || response.reflection == nil
                    || response.sources?.contains { $0.memoryTier == .working } == true)
        }
    }

    @Test func boundsHelpersRejectOversizedCardsAndLessons() {
        let card = RuntimeReasoningCard(basedOn: [.init(sourceIndex: nil, memoryTier: .semantic)], assumptions: [],
                                        confidence: .low, openQuestions: [], nextStep: nil)
        #expect(!card.isWithinBounds)  // non-working tiers need a source index
        #expect(!RuntimeLessonProposal(kind: .fact, text: "", sourceRefs: []).isWithinBounds)
        #expect(RuntimeLessonProposal(kind: .fact, text: "Sam owns pricing", sourceRefs: ["note:1"]).isWithinBounds)
        #expect(!RuntimeBundleVersion.isValid("v2") && RuntimeBundleVersion.isValid(String(repeating: "a", count: 64)))
    }

    @Test func supervisionLevelEncodes() throws {
        let data = try JSONEncoder().encode(RuntimeRequestMetadata(sessionId: "s", supervision: .card))
        #expect(String(decoding: data, as: UTF8.self).contains("\"supervision\":\"card\""))
    }

    @Test func transactionIdEncodesForCrossCallTraceCorrelation() throws {
        let tx = "6f9619ff-8b86-d011-b42d-00c04fc964ff"
        let data = try JSONEncoder().encode(RuntimeRequestMetadata(sessionId: "s", transactionId: tx))
        #expect(String(decoding: data, as: UTF8.self).contains("\"transactionId\":\"\(tx)\""))
    }

    @Test func modelRequestEncodesToSchemaShape() throws {
        let request = RuntimeModelRequest(
            requestId: "r1", modelProfile: "chat.default",
            messages: [.user("hi"), RuntimeMessage(role: .assistant, content: [.toolCall(id: "t", name: "memory.search", arguments: [:])]),
                       RuntimeMessage(role: .user, content: [.toolResult(toolCallId: "t", content: "[]", isError: false)])],
            tools: [RuntimeToolDefinition(name: "memory.search", description: "d", inputSchema: ["type": .string("object")])]
        )
        guard case .object(let object) = try RuntimeEnvelopeCodec.jsonValue(request) else { Issue.record("not an object"); return }
        #expect(object["modelProfile"] == .string("chat.default"))
        #expect(object["instructions"] == nil)
        guard case .array(let messages)? = object["messages"], case .object(let third) = messages[2],
              case .array(let parts)? = third["content"], case .object(let part) = parts[0] else {
            Issue.record("bad messages shape"); return
        }
        #expect(part["type"] == .string("tool_result"))
        #expect(part["toolCallId"] == .string("t"))
    }
}

// MARK: - Connection

@Suite struct RuntimeConnectionTests {
    @Test func helloAndPing() async throws {
        let (connection, runtime, _) = await makeConnection()
        let hello = try await connection.hello(hostVersion: "t", timeout: .seconds(2))
        #expect(hello.protocolVersion == 1)
        try await connection.ping(timeout: .seconds(2))
        #expect(await runtime.methods() == [.hello, .ping])
    }

    @Test func generateReturnsTypedResponse() async throws {
        let (connection, _, _) = await makeConnection()
        let response = try await connection.generate(sampleRequest, timeout: .seconds(2))
        #expect(response.content == "Hello there")
    }

    @Test func streamYieldsDeltasThenDone() async throws {
        let (connection, _, _) = await makeConnection()
        let (events, error) = await collect(await connection.stream(sampleRequest, timeout: .seconds(2)))
        #expect(error == nil)
        #expect(events.prefix(2) == [.textDelta("Hello"), .textDelta(" there")])
        guard case .done(let response)? = events.last else { Issue.record("no done"); return }
        #expect(response.content == "Hello there")
    }

    @Test func runtimeErrorIsTyped() async throws {
        let (connection, _, _) = await makeConnection()
        await #expect(throws: RuntimeHostError.self) {
            _ = try await connection.request(.memorySearch, params: [:], timeout: .seconds(2))
        }
    }

    @Test func timeoutFailsTypedAndCancelsRemotely() async throws {
        var script = ScriptedRuntime.Script()
        script.silent = true
        let (connection, runtime, _) = await makeConnection(script)
        await #expect(throws: RuntimeHostError.timeout) {
            _ = try await connection.generate(sampleRequest, timeout: .milliseconds(50))
        }
        #expect(await eventually { await runtime.methods().contains(.cancel) })
    }

    @Test func consumerCancelMidStreamSendsRuntimeCancel() async throws {
        var script = ScriptedRuntime.Script()
        script.streamWords = (0..<50).map { "w\($0) " }
        script.eventDelay = .milliseconds(20)
        let (connection, runtime, _) = await makeConnection(script)
        let stream = await connection.stream(sampleRequest, timeout: .seconds(5))
        let consumer = Task { () -> Int in
            var count = 0
            do { for try await _ in stream { count += 1 } } catch {}
            return count
        }
        #expect(await eventually { await !runtime.methods().isEmpty })
        try await Task.sleep(for: .milliseconds(60))
        consumer.cancel()
        let received = await consumer.value
        #expect(received < 50)
        #expect(await eventually { await runtime.cancelTargets().count == 1 })
    }

    @Test func generationBumpCancelsStaleStream() async throws {
        var script = ScriptedRuntime.Script()
        script.streamWords = (0..<50).map { "w\($0)" }
        script.eventDelay = .milliseconds(20)
        let (connection, runtime, _) = await makeConnection(script)
        let stream = await connection.stream(sampleRequest, timeout: .seconds(5))
        let result = Task { await collect(stream) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(await connection.bumpGeneration() == 1)
        let (events, error) = await result.value
        #expect(error as? RuntimeHostError == .staleGeneration)
        #expect(!events.contains { if case .done = $0 { true } else { false } })
        #expect(await eventually { await runtime.cancelTargets().count == 1 })
        // New work under the new generation still completes.
        let (fresh, freshError) = await collect(await connection.stream(sampleRequest, timeout: .seconds(5)))
        #expect(freshError == nil && fresh.count == 51)
    }

    @Test func transportCloseFailsInFlightWithConnectionLost() async throws {
        var script = ScriptedRuntime.Script()
        script.silent = true
        let (connection, _, transport) = await makeConnection(script)
        let call = Task { try await connection.generate(sampleRequest, timeout: .seconds(5)) }
        try await Task.sleep(for: .milliseconds(30))
        transport.finish()
        await #expect(throws: RuntimeHostError.connectionLost) { _ = try await call.value }
        #expect(await connection.isOpen == false)
        await #expect(throws: RuntimeHostError.connectionLost) { try await connection.ping(timeout: .seconds(1)) }
    }

    @Test func framingErrorClosesTheConnection() async throws {
        let (connection, _, transport) = await makeConnection()
        transport.fail(LengthPrefixedFrame.FrameError.invalidLength(0))
        await connection.waitUntilClosed()
        #expect(await connection.isOpen == false)
    }

    @Test func malformedAndUnsolicitedFramesAreDroppedNotFatal() async throws {
        let (connection, _, transport) = await makeConnection()
        transport.deliverRaw(Data("not json".utf8))
        transport.deliverRaw(Data("{\"protocolVersion\":2,\"id\":\"x\",\"result\":{}}".utf8))
        try transport.deliver(RuntimeEnvelopeCodec.result(inReplyTo: "nobody", result: [:]))
        #expect(await eventually { await connection.droppedFrames == 3 })
        try await connection.ping(timeout: .seconds(2))
    }

    @Test func hostRequestsAreAnsweredByTheHandlerAndDeniedByDefault() async throws {
        struct Credentials: RuntimeHostHandler {
            func handle(method: RuntimeMethod, params: [String: JSONValue]) async throws -> [String: JSONValue] {
                ["provider": params["provider"] ?? .null, "secret": .string("placeholder")]
            }
        }
        var script = ScriptedRuntime.Script()
        script.credentialProbe = true
        for (handler, expectResult) in [(Credentials() as RuntimeHostHandler, true), (DenyAllHostHandler(), false)] {
            let (connection, runtime, _) = await makeConnection(script, host: handler)
            _ = try await connection.hello(hostVersion: "t", timeout: .seconds(2))
            _ = try await connection.generate(sampleRequest, timeout: .seconds(2))
            #expect(await eventually { await !runtime.hostReplies.isEmpty })
            let reply = await runtime.hostReplies.first
            switch reply {
            case .response(_, "probe-1", let result)?: #expect(expectResult && result["secret"] == .string("placeholder"))
            case .error(_, "probe-1", let error)?: #expect(!expectResult && error.code == .policyDenied)
            default: Issue.record("unexpected host reply")
            }
        }
    }
}
