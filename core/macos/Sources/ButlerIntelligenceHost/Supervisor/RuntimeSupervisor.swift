import Foundation
import os

private let supervisorLogger = Logger(subsystem: "com.metacogna.butler", category: "runtime-supervisor")

public enum RuntimeSupervisorFailure: Sendable, Equatable {
    case launchFailed
    case incompatibleVersion
    case crashLoop
}

public enum RuntimeSupervisorState: Sendable, Equatable {
    case idle
    case starting
    case ready(runtimeVersion: String)
    case restarting(attempt: Int)
    case failed(RuntimeSupervisorFailure)
    case stopped
}

/// Owns the runtime process lifecycle. Butler for Mac stays the authority: the supervisor
/// decides when the runtime runs, and every in-flight call fails with a typed error on a crash.
public actor RuntimeSupervisor {
    public typealias Sleep = @Sendable (Duration) async throws -> Void

    /// Nonisolated default sleep. (A closure formed as an actor-init default argument crashed the
    /// task allocator with "freed pointer was not the last allocation" on Swift 6.3.)
    @Sendable public nonisolated static func systemSleep(_ duration: Duration) async throws {
        let (seconds, attoseconds) = duration.components
        let nanoseconds = max(0, seconds) * 1_000_000_000 + max(0, attoseconds) / 1_000_000_000
        try await Task.sleep(nanoseconds: UInt64(clamping: nanoseconds))
    }

    private let configuration: RuntimeLaunchConfiguration
    private let launcher: RuntimeLauncher
    private let hostHandler: RuntimeHostHandler
    private let hostFeatures: [String]
    private let observer: RuntimeCallObserver?
    private let sleep: Sleep
    public private(set) var state: RuntimeSupervisorState = .idle
    public private(set) var capabilities: [RuntimeModelCapabilities] = []
    /// The behaviour bundle the runtime reported at hello (nil from an older runtime).
    public private(set) var bundleVersion: String?
    public private(set) var launchCount = 0
    private var process: RuntimeProcessHandle?
    private var connection: RuntimeConnection?
    private var crashTimes: [ContinuousClock.Instant] = []
    private var stopping = false
    private var launchID = 0

    public init(
        configuration: RuntimeLaunchConfiguration,
        launcher: RuntimeLauncher = FoundationRuntimeLauncher(),
        hostHandler: RuntimeHostHandler = DenyAllHostHandler(),
        hostFeatures: [String] = [],
        observer: RuntimeCallObserver? = nil,
        sleep: @escaping Sleep = RuntimeSupervisor.systemSleep
    ) {
        self.observer = observer
        self.configuration = configuration
        self.launcher = launcher
        self.hostHandler = hostHandler
        self.hostFeatures = hostFeatures
        self.sleep = sleep
    }

    /// Starts the runtime and completes the version handshake. Idempotent while running.
    public func start() async throws {
        switch state {
        case .ready, .starting, .restarting: return
        case .failed(.incompatibleVersion), .failed(.crashLoop): throw RuntimeHostError.notRunning
        default: break
        }
        stopping = false
        crashTimes.removeAll()
        try await launchAndHandshake()
    }

    /// The live connection, or `notRunning` while starting, restarting, failed, or stopped.
    public func activeConnection() throws -> RuntimeConnection {
        guard case .ready = state, let connection else { throw RuntimeHostError.notRunning }
        return connection
    }

    /// Context changed: stale model work is cancelled and may not render (repo invariant).
    @discardableResult
    public func bumpGeneration() async -> Int? {
        await connection?.bumpGeneration()
    }

    /// Health check; a runtime that misses a ping is terminated and restarted.
    @discardableResult
    public func ping(timeout: Duration = .seconds(5)) async -> Bool {
        guard case .ready = state, let connection, let process else { return false }
        do {
            try await connection.ping(timeout: timeout)
            return true
        } catch {
            supervisorLogger.error("runtime missed health ping")
            await process.terminate()
            return false
        }
    }

    /// Graceful stop: `runtime.shutdown`, then terminate if it does not exit in time.
    public func shutdown() async {
        stopping = true
        guard let process else {
            state = .stopped
            return
        }
        let timeout = configuration.shutdownTimeout
        if let connection { try? await connection.shutdown(timeout: timeout) }
        // Escalate to terminate if the runtime has not exited within the timeout.
        let sleep = self.sleep
        let escalation = Task {
            try await sleep(timeout)
            await process.terminate()
        }
        _ = await process.waitForExit()
        escalation.cancel()
        await connection?.close()
        self.process = nil
        self.connection = nil
        state = .stopped
    }

    // MARK: - Lifecycle

    private func launchAndHandshake() async throws {
        state = .starting
        launchID += 1
        launchCount += 1
        let currentLaunch = launchID
        let handle: RuntimeProcessHandle
        do {
            handle = try launcher.launch(configuration)
        } catch {
            state = .failed(.launchFailed)
            throw RuntimeHostError.notRunning
        }
        let connection = RuntimeConnection(transport: handle.transport, hostHandler: hostHandler, observer: observer)
        await connection.start()
        process = handle
        self.connection = connection
        Task { [weak self] in
            let code = await handle.waitForExit()
            await self?.processExited(launch: currentLaunch, code: code)
        }
        do {
            let hello = try await connection.hello(hostVersion: configuration.hostVersion, timeout: configuration.helloTimeout,
                                                   features: hostFeatures)
            guard launchID == currentLaunch, !stopping else { return }
            capabilities = hello.capabilities
            bundleVersion = hello.bundleVersion
            state = .ready(runtimeVersion: hello.runtimeVersion)
        } catch RuntimeHostError.runtime(let payload) where payload.code == .unsupportedVersion {
            state = .failed(.incompatibleVersion)
            stopping = true
            await handle.terminate()
            throw RuntimeHostError.runtime(payload)
        } catch {
            // Treated as a crash: terminate, and the exit handler decides whether to restart.
            await handle.terminate()
            throw error
        }
    }

    private func processExited(launch: Int, code: Int32) async {
        guard launch == launchID else { return }
        await connection?.close()  // in-flight calls fail with .connectionLost
        connection = nil
        process = nil
        guard !stopping else { return }
        supervisorLogger.error("runtime exited unexpectedly (status \(code, privacy: .public))")
        let now = ContinuousClock.now
        crashTimes = crashTimes.filter { now - $0 < configuration.restart.window } + [now]
        guard crashTimes.count < configuration.restart.maxCrashes else {
            state = .failed(.crashLoop)
            return
        }
        let attempt = crashTimes.count
        state = .restarting(attempt: attempt)
        let sleep = self.sleep
        try? await sleep(configuration.restart.delay(afterCrash: attempt))
        guard !stopping, launch == launchID else { return }
        try? await launchAndHandshake()
    }
}
