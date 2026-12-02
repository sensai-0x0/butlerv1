import ButlerCore
@testable import ButlerIntelligenceHost
import Foundation
import Testing

actor TraceCollector {
    private(set) var traces: [RuntimeCallTrace] = []
    func add(_ trace: RuntimeCallTrace) { traces.append(trace) }
}

func tracedConnection(_ script: ScriptedRuntime.Script = .init()) async -> (RuntimeConnection, TraceCollector, ScriptedRuntime) {
    let transport = InMemoryTransport()
    let runtime = ScriptedRuntime(transport: transport, script: script)
    Task { await runtime.run() }
    let collector = TraceCollector()
    let connection = RuntimeConnection(transport: transport, observer: { await collector.add($0) })
    await connection.start()
    return (connection, collector, runtime)
}

@Suite struct RuntimeTraceTests {
    @Test func generateTracesShapeOnly() async throws {
        let (connection, collector, _) = await tracedConnection()
        let request = RuntimeModelRequest(requestId: "req-1", modelProfile: "chat.default", messages: [.user("secret question")],
                                          metadata: RuntimeRequestMetadata(sessionId: "s1", contextRefIds: ["a", "b"]))
        _ = try await connection.generate(request, timeout: .seconds(2))
        let trace = try #require(await collector.traces.first)
        #expect(trace.outcome == .ok && trace.method == "generate" && trace.profile == "chat.default")
        #expect(trace.requestId == "req-1" && trace.sessionId == "s1" && trace.contextRefCount == 2)
        #expect(trace.model == "fake-1" && trace.inputTokens == 1 && trace.outputTokens == 2)
        #expect(!String(describing: trace).contains("secret question"))
    }

    @Test func timeoutsAndStreamsAreTraced() async throws {
        var silent = ScriptedRuntime.Script()
        silent.silent = true
        let (slow, slowTraces, _) = await tracedConnection(silent)
        await #expect(throws: RuntimeHostError.timeout) { _ = try await slow.generate(sampleRequest, timeout: .milliseconds(50)) }
        #expect(await slowTraces.traces.first?.outcome == .timeout)

        let (connection, collector, _) = await tracedConnection()
        let (events, error) = await collect(await connection.stream(sampleRequest, timeout: .seconds(2)))
        #expect(error == nil && events.count == 3)
        let trace = try #require(await collector.traces.first)
        #expect(trace.method == "stream" && trace.outcome == .ok && trace.firstEventMs != nil)
    }

    @Test func cancelledAndStaleStreamsAreTraced() async throws {
        var script = ScriptedRuntime.Script()
        script.streamWords = (0..<100).map { "w\($0)" }
        script.eventDelay = .milliseconds(20)
        let (connection, collector, runtime) = await tracedConnection(script)
        let stream = await connection.stream(sampleRequest, timeout: .seconds(5))
        let consumer = Task { do { for try await _ in stream {} } catch {} }
        try await Task.sleep(for: .milliseconds(60))
        consumer.cancel()
        #expect(await eventually { await collector.traces.first?.outcome == .cancelled })
        #expect(await eventually { await runtime.cancelTargets().count == 1 })

        let stale = Task { await collect(await connection.stream(sampleRequest, timeout: .seconds(5))) }
        try await Task.sleep(for: .milliseconds(60))
        await connection.bumpGeneration()
        _ = await stale.value
        #expect(await eventually { let traces = await collector.traces; return traces.count == 2 && traces.last?.outcome == .stale })
    }

    @Test func costTablePricesKnownModelsOnly() {
        #expect(RuntimeCostTable.microsUSD(model: "claude-haiku-5-5", inputTokens: 1_000_000, outputTokens: 0) == 100_000)
        #expect(RuntimeCostTable.microsUSD(model: "claude-opus-5-5", inputTokens: 1_000, outputTokens: 1_000) == 24_000)
        #expect(RuntimeCostTable.microsUSD(model: "gemini-2.5-flash", inputTokens: 10, outputTokens: 10) == nil)
        #expect(RuntimeCostTable.microsUSD(model: nil, inputTokens: 10, outputTokens: 10) == nil)
    }
}
