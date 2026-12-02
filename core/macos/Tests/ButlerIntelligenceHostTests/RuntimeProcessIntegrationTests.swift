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
