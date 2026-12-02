import ButlerCore
@testable import ButlerIntelligenceHost
import Foundation
import Testing

@Suite struct RuntimeLaunchConfigurationTests {
    @Test func environmentIsScrubbedToTheAllowList() {
        let env = RuntimeLaunchConfiguration.scrubbedEnvironment([
            "PATH": "/usr/bin", "HOME": "/Users/x", "ANTHROPIC_API_KEY": "nope", "OPENAI_API_KEY": "nope",
            "AWS_SECRET_ACCESS_KEY": "nope", "PYTHONPATH": "/evil", "PYTHONUNBUFFERED": "0",
        ])
        #expect(env == ["PATH": "/usr/bin", "HOME": "/Users/x", "PYTHONUNBUFFERED": "1", "PYTHONDONTWRITEBYTECODE": "1"])
    }

    @Test func developmentConfigurationNeverPassesSecretsInArgv() {
        let config = RuntimeLaunchConfiguration.developmentUV(
            uvExecutable: URL(fileURLWithPath: "/opt/uv"), intelligencePackage: URL(fileURLWithPath: "/repo/core/intelligence"),
            provider: "fake", hostVersion: "1", inheritedEnvironment: ["ANTHROPIC_API_KEY": "nope"]
        )
        #expect(Array(config.arguments.suffix(4)) == ["-m", "butler_runtime", "--provider", "fake"])
        #expect(config.workingDirectory?.path == "/repo/core/intelligence")
        #expect(!config.arguments.joined().contains("nope"))
        #expect(config.environment["ANTHROPIC_API_KEY"] == nil)
    }

    @Test func langSmithTracingAddsExtraAndFlagsButNeverTheKey() {
        let tracing = LangSmithTracingOptions(
            project: "butler-runtime-dev",
            keyFile: URL(fileURLWithPath: "/Users/dev/.config/butler/langsmith.key"),
            workspaceID: UUID(uuidString: "564F905B-013C-41A5-861C-FBCE2A96EB54")
        )
        let config = RuntimeLaunchConfiguration.developmentUV(
            uvExecutable: URL(fileURLWithPath: "/opt/uv"), intelligencePackage: URL(fileURLWithPath: "/repo/core/intelligence"),
            provider: "anthropic", hostVersion: "1", tracing: tracing, inheritedEnvironment: ["LANGSMITH_API_KEY": "nope"]
        )
        #expect(config.arguments.starts(with: ["run", "--project", "/repo/core/intelligence", "--quiet", "--extra", "tracing"]))
        #expect(Array(config.arguments.suffix(6)) == [
            "--langsmith-project", "butler-runtime-dev",
            "--langsmith-key-file", "/Users/dev/.config/butler/langsmith.key",
            "--langsmith-workspace-id", "564f905b-013c-41a5-861c-fbce2a96eb54",
        ])
        #expect(!config.arguments.contains("--langsmith-include-content"))
        #expect(config.environment["LANGSMITH_API_KEY"] == nil)
        let untraced = RuntimeLaunchConfiguration.developmentUV(
            uvExecutable: URL(fileURLWithPath: "/opt/uv"), intelligencePackage: URL(fileURLWithPath: "/repo"),
            provider: "fake", hostVersion: "1")
        #expect(!untraced.arguments.contains("--extra") && !untraced.arguments.contains { $0.hasPrefix("--langsmith") })
    }

    @Test func backoffGrowsAndIsCapped() {
        let policy = RestartPolicy(baseDelay: .milliseconds(100), maxDelay: .seconds(1), maxCrashes: 5, window: .seconds(60))
        #expect(policy.delay(afterCrash: 1) == .milliseconds(100))
        #expect(policy.delay(afterCrash: 3) == .milliseconds(400))
        #expect(policy.delay(afterCrash: 10) == .seconds(1))
    }
}

@Suite struct RuntimeSupervisorTests {
    @Test func startHandshakesAndBecomesReady() async throws {
        let launcher = FakeLauncher()
        let supervisor = RuntimeSupervisor(configuration: testConfiguration, launcher: launcher)
        try await supervisor.start()
        #expect(await supervisor.state == .ready(runtimeVersion: "0.1.0-test"))
        try await supervisor.start()  // idempotent
        #expect(launcher.count == 1)
        let connection = try await supervisor.activeConnection()
        #expect(try await connection.generate(sampleRequest, timeout: .seconds(2)).content == "Hello there")
        #expect(await supervisor.ping())
    }

    @Test func crashFailsInFlightTypedThenRestarts() async throws {
        var answeringButSlow = ScriptedRuntime.Script()
        answeringButSlow.streamWords = (0..<100).map { "w\($0)" }
        answeringButSlow.eventDelay = .milliseconds(20)
        let launcher2 = FakeLauncher(scripts: [answeringButSlow, .init()])
        let supervisor = RuntimeSupervisor(configuration: testConfiguration, launcher: launcher2)
        try await supervisor.start()
        let connection = try await supervisor.activeConnection()
        let stream = await connection.stream(sampleRequest, timeout: .seconds(5))
        let result = Task { await collect(stream) }
        try await Task.sleep(for: .milliseconds(50))
        launcher2.last?.crash()
        let (_, error) = await result.value
        #expect(error as? RuntimeHostError == .connectionLost)
        #expect(await eventually { await supervisor.state == .ready(runtimeVersion: "0.1.0-test") && launcher2.count == 2 })
        let fresh = try await supervisor.activeConnection()
        #expect(try await fresh.generate(sampleRequest, timeout: .seconds(2)).content == "Hello there")
    }

    @Test func crashLoopBreakerStopsRestarting() async throws {
        let launcher = FakeLauncher()
        let supervisor = RuntimeSupervisor(configuration: testConfiguration, launcher: launcher)
        try await supervisor.start()
        for expected in 1...3 {
            #expect(await eventually { launcher.count == expected })
            #expect(await eventually { if case .ready = await supervisor.state { true } else { false } } || expected == 3)
            launcher.last?.crash()
        }
        #expect(await eventually { await supervisor.state == .failed(.crashLoop) })
        #expect(launcher.count == 3)
        await #expect(throws: RuntimeHostError.notRunning) { try await supervisor.activeConnection() }
        await #expect(throws: RuntimeHostError.notRunning) { try await supervisor.start() }
    }

    @Test func incompatibleVersionFailsWithoutRestart() async throws {
        var script = ScriptedRuntime.Script()
        script.rejectHello = .unsupportedVersion
        let launcher = FakeLauncher(scripts: [script])
        let supervisor = RuntimeSupervisor(configuration: testConfiguration, launcher: launcher)
        await #expect(throws: RuntimeHostError.self) { try await supervisor.start() }
        #expect(await supervisor.state == .failed(.incompatibleVersion))
        try await Task.sleep(for: .milliseconds(50))
        #expect(launcher.count == 1)
    }

    @Test func launchFailureIsReported() async throws {
        let launcher = FakeLauncher()
        launcher.failLaunch = true
        let supervisor = RuntimeSupervisor(configuration: testConfiguration, launcher: launcher)
        await #expect(throws: RuntimeHostError.notRunning) { try await supervisor.start() }
        #expect(await supervisor.state == .failed(.launchFailed))
    }

    @Test func shutdownIsGracefulAndDoesNotRestart() async throws {
        let launcher = FakeLauncher()
        let supervisor = RuntimeSupervisor(configuration: testConfiguration, launcher: launcher)
        try await supervisor.start()
        let process = try #require(launcher.last)
        await supervisor.shutdown()
        #expect(await supervisor.state == .stopped)
        #expect(await process.runtime.methods().last == .shutdown)
        try await Task.sleep(for: .milliseconds(50))
        #expect(launcher.count == 1)
    }

    @Test func generationBumpPassesThroughToTheConnection() async throws {
        let supervisor = RuntimeSupervisor(configuration: testConfiguration, launcher: FakeLauncher())
        try await supervisor.start()
        #expect(await supervisor.bumpGeneration() == 1)
    }
}
