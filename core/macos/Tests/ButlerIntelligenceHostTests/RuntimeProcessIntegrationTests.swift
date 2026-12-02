import ButlerCore
@testable import ButlerIntelligenceHost
import Foundation
import Testing

/// Spawns the real Python runtime (fake provider) through uv: handshake, stream, cancel, shutdown.
/// Skipped when uv is not installed.
@Suite(.enabled(if: RuntimeLaunchConfiguration.locateUV() != nil, "uv is not installed"), .serialized)
struct RuntimeProcessIntegrationTests {
    static let package = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("intelligence")

    func supervisor(delayMs: Int = 0) -> RuntimeSupervisor {
        var config = RuntimeLaunchConfiguration.developmentUV(
            uvExecutable: RuntimeLaunchConfiguration.locateUV()!,
            intelligencePackage: Self.package,
            provider: "fake",
            hostVersion: "integration",
            extraArguments: ["--fake-delay-ms", String(delayMs)]
        )
        config.helloTimeout = .seconds(120)  // first run may build the uv environment
        return RuntimeSupervisor(configuration: config)
    }

    @Test func streamsEndToEndAndShutsDownCleanly() async throws {
        let supervisor = supervisor()
        try await supervisor.start()
        let connection = try await supervisor.activeConnection()
        let request = RuntimeModelRequest(modelProfile: "chat.default", messages: [.user("hello from swift")])
        let (events, error) = await collect(await connection.stream(request, timeout: .seconds(30)))
        #expect(error == nil)
        let text = events.compactMap { if case .textDelta(let t) = $0 { t } else { nil } }.joined()
        #expect(text == "You said: hello from swift")
        guard case .done(let response)? = events.last else { Issue.record("no done event"); return }
        #expect(response.provider == "fake")
        await supervisor.shutdown()
        #expect(await supervisor.state == .stopped)
    }

    /// End to end from Swift: the runtime routes each task to a tier (fake models are named per tier).
    /// ADR-0021 end to end: the real runtime streams the answer, then one done carrying a reasoning card and a
    /// shape-only reflection that Swift decodes strictly; without `card` there is a reflection but no card.
    @Test func askTurnsCarryAReasoningCardAndReflection() async throws {
        let supervisor = supervisor()
        try await supervisor.start()
        let connection = try await supervisor.activeConnection()
        var transcript = ConversationTranscript()
        let request = transcript.ask("What did we decide about pricing?")
        var sawText = false
        for try await event in await connection.stream(request, timeout: .seconds(30)) {
            if case .textDelta = event { sawText = true }
            transcript.apply(event)
        }
        let turn = try #require(transcript.turns.last)
        #expect(sawText && turn.state == .complete)
        #expect(turn.card?.confidence == .medium && turn.reflection?.cardStatus == .ok)
        let plain = try await connection.generate(RuntimeModelRequest(modelProfile: "summarize.fast", messages: [.user("Summarize this")]),
                                                  timeout: .seconds(30))
        #expect(plain.card == nil && plain.reflection?.cardStatus == .skipped)
        await supervisor.shutdown()
    }

    @Test func complexityRoutingPicksTheTierPerTask() async throws {
        let supervisor = supervisor()
        try await supervisor.start()
        let connection = try await supervisor.activeConnection()
        func model(_ profile: String, _ text: String, hint: RuntimeComplexityHint? = nil) async throws -> String {
            let request = RuntimeModelRequest(modelProfile: profile, messages: [.user(text)],
                                              metadata: RuntimeRequestMetadata(complexityHint: hint))
            return try await connection.generate(request, timeout: .seconds(30)).model
        }
        #expect(try await model("summarize.fast", "Summarize the board notes") == "fake-fast")
        #expect(try await model("draft.standard", "Draft an update") == "fake-standard")
        #expect(try await model("reason.deep", "Why did it fail?") == "fake-deep")
        #expect(try await model("chat.default", "summarize this") == "fake-fast")
        #expect(try await model("chat.default", String(repeating: "Plan the migration and compare the trade-offs. ", count: 10)) == "fake-deep")
        #expect(try await model("chat.default", "summarize this", hint: .deep) == "fake-deep")
        let summary = try await RuntimeLLMClient(supervisor: supervisor).summarize(text: "notes")
        #expect(summary.hasPrefix("You said:"))
        await supervisor.shutdown()
    }

    /// Release gates (P7.7) measured against the real runtime process with the fake provider.
    /// Budgets: first event < 2 s, Stop ends the stream < 500 ms, crash → ready again < 15 s.
    @Test func releaseGateBudgets() async throws {
        let supervisor = supervisor(delayMs: 50)
        try await supervisor.start()
        let connection = try await supervisor.activeConnection()
        let long = RuntimeModelRequest(modelProfile: "chat.default",
                                       messages: [.user((0..<60).map { "w\($0)" }.joined(separator: " "))])
        let started = ContinuousClock.now
        let stream = await connection.stream(long, timeout: .seconds(30))
        var iterator = stream.makeAsyncIterator()
        _ = try await iterator.next()
        let firstEvent = ContinuousClock.now - started
        #expect(firstEvent < .seconds(2), "first event took \(firstEvent)")

        let consumer = Task { () -> Duration in
            var it = iterator
            let stopAt = ContinuousClock.now
            do { while try await it.next() != nil {} } catch {}
            return ContinuousClock.now - stopAt
        }
        consumer.cancel()
        let cancelLatency = await consumer.value
        #expect(cancelLatency < .milliseconds(500), "cancel took \(cancelLatency)")

        let crashAt = ContinuousClock.now
        await (try? supervisor.activeConnection())?.close()  // simulate the runtime dying under us
        let recovered = await eventually(timeout: .seconds(15)) {
            if case .ready = await supervisor.state, (try? await supervisor.activeConnection()) != nil { return true }
            return false
        }
        #expect(recovered, "no recovery within 15 s (\(ContinuousClock.now - crashAt))")
        await supervisor.shutdown()
    }

    @Test func cancelMidStreamAndTypedProviderErrors() async throws {
        let supervisor = supervisor(delayMs: 50)
        try await supervisor.start()
        let connection = try await supervisor.activeConnection()
        let long = RuntimeModelRequest(modelProfile: "chat.default",
                                       messages: [.user((0..<40).map { "w\($0)" }.joined(separator: " "))])
        let stream = await connection.stream(long, timeout: .seconds(30))
        let consumer = Task { () -> Int in
            var n = 0
            do { for try await _ in stream { n += 1; if n == 3 { break } } } catch {}
            return n
        }
        #expect(await consumer.value == 3)
        let failing = RuntimeModelRequest(modelProfile: "chat.default", messages: [.user("#fault:provider_rate_limited")])
        do {
            _ = try await connection.generate(failing, timeout: .seconds(30))
            Issue.record("expected a typed error")
        } catch RuntimeHostError.runtime(let payload) {
            #expect(payload.code == .providerRateLimited && payload.retryable)
        }
        try await connection.ping(timeout: .seconds(5))
        await supervisor.shutdown()
    }
}
