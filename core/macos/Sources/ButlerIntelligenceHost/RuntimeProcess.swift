import Foundation

/// How to launch the runtime. The environment is always scrubbed to an allow-list: provider
/// keys never travel through env or argv (ADR-0014); they come over `host.credentials.get`.
public struct RuntimeLaunchConfiguration: Sendable {
    public static let environmentAllowList: Set<String> = ["PATH", "HOME", "TMPDIR", "LANG", "LC_ALL", "LC_CTYPE", "USER", "LOGNAME"]
    public static let fixedEnvironment = ["PYTHONUNBUFFERED": "1", "PYTHONDONTWRITEBYTECODE": "1"]

    public var executableURL: URL
    public var arguments: [String]
    public var workingDirectory: URL?
    public private(set) var environment: [String: String]
    public var hostVersion: String
    public var helloTimeout: Duration
    public var shutdownTimeout: Duration
    public var restart: RestartPolicy
    /// Developer-only tracing this launch enables. `CredentialBroker` derives its tracing grant from it.
    public private(set) var tracing: LangSmithTracingOptions?
    /// Unified-logging category for this sidecar's validated stderr diagnostics (`runtime`, `supervisor`).
    public var logCategory = "runtime"

    public init(
        executableURL: URL,
        arguments: [String],
        workingDirectory: URL? = nil,
        inheritedEnvironment: [String: String] = ProcessInfo.processInfo.environment,
        hostVersion: String,
        helloTimeout: Duration = .seconds(30),
        shutdownTimeout: Duration = .seconds(3),
        restart: RestartPolicy = RestartPolicy()
    ) {
        self.executableURL = executableURL
        self.arguments = arguments
        self.workingDirectory = workingDirectory
        self.environment = Self.scrubbedEnvironment(inheritedEnvironment)
        self.hostVersion = hostVersion
        self.helloTimeout = helloTimeout
        self.shutdownTimeout = shutdownTimeout
        self.restart = restart
    }

    public static func scrubbedEnvironment(_ inherited: [String: String]) -> [String: String] {
        inherited.filter { environmentAllowList.contains($0.key) }.merging(fixedEnvironment) { _, fixed in fixed }
    }

    /// Dev builds (D2): run the package from the repo through uv. Packaging inside the signed
    /// app is an open decision, so release builds must supply their own configuration.
    /// `tracing` enables developer-only LangSmith tracing (ADR-0018); it is never set in release builds.
    /// `logLevel` is the runtime's stderr diagnostics threshold from `config/*.yaml` (`logging.runtime`).
    public static func developmentUV(
        uvExecutable: URL,
        intelligencePackage: URL,
        provider: String,
        hostVersion: String,
        cloudProviders: [String] = ["anthropic"],
        fastProvider: String = "anthropic",
        extraArguments: [String] = [],
        tracing: LangSmithTracingOptions? = nil,
        logLevel: String? = nil,
        inheritedEnvironment: [String: String] = ProcessInfo.processInfo.environment
    ) -> RuntimeLaunchConfiguration {
        #if DEBUG
        let tracing = tracing
        #else
        let tracing: LangSmithTracingOptions? = nil  // release builds never trace (ADR-0018)
        #endif
        let extras = tracing == nil ? [] : ["--extra", "tracing"]
        var configuration = RuntimeLaunchConfiguration(
            executableURL: uvExecutable,
            arguments: ["run", "--project", intelligencePackage.path, "--locked", "--quiet"] + extras
                + ["python", "-m", "butler_runtime", "--provider", provider]
                + (provider == "fake" ? [] : ["--providers", cloudProviders.joined(separator: ","), "--fast-provider", fastProvider])
                + (tracing?.arguments ?? []) + (logLevel.map { ["--log-level", $0] } ?? []) + extraArguments,
            workingDirectory: privateWorkingDirectory(),
            inheritedEnvironment: inheritedEnvironment,
            hostVersion: hostVersion
        )
        configuration.tracing = tracing
        return configuration
    }

    /// An owner-only (0700) scratch directory the runtime runs in (P3.6); created by the launcher.
    public static func privateWorkingDirectory(base: URL = FileManager.default.temporaryDirectory) -> URL {
        base.appendingPathComponent("butler-runtime-\(getuid())", isDirectory: true)
    }

    /// Common uv install locations; nil when uv is not installed.
    public static func locateUV(fileManager: FileManager = .default, home: String = NSHomeDirectory()) -> URL? {
        ["\(home)/.local/bin/uv", "/opt/homebrew/bin/uv", "/usr/local/bin/uv", "\(home)/.cargo/bin/uv"]
            .first { fileManager.isExecutableFile(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }
}

/// Developer-only LangSmith tracing of model calls (ADR-0018). No key is passed at all: the runtime
/// asks for it over `host.credentials.get`, and `CredentialBroker` (with `devTracingEnabled`) reads it
/// from the Keychain. Content (prompts, completions) is excluded unless `includeContent`.
public struct LangSmithTracingOptions: Sendable, Equatable {
    public var project: String
    public var endpoint: URL?
    public var workspaceID: UUID?
    public var includeContent: Bool

    public init(project: String, endpoint: URL? = nil, workspaceID: UUID? = nil, includeContent: Bool = false) {
        self.project = project
        self.endpoint = endpoint
        self.workspaceID = workspaceID
        self.includeContent = includeContent
    }

    public var arguments: [String] {
        var args = ["--langsmith-project", project]
        if let endpoint { args += ["--langsmith-endpoint", endpoint.absoluteString] }
        if let workspaceID { args += ["--langsmith-workspace-id", workspaceID.uuidString.lowercased()] }
        if includeContent { args.append("--langsmith-include-content") }
        return args
    }
}

/// Exponential backoff with a crash-loop breaker.
public struct RestartPolicy: Sendable, Equatable {
    public var baseDelay: Duration
    public var maxDelay: Duration
    public var maxCrashes: Int
    public var window: Duration

    public init(baseDelay: Duration = .milliseconds(500), maxDelay: Duration = .seconds(30), maxCrashes: Int = 5, window: Duration = .seconds(120)) {
        self.baseDelay = baseDelay
        self.maxDelay = maxDelay
        self.maxCrashes = maxCrashes
        self.window = window
    }

    public func delay(afterCrash attempt: Int) -> Duration {
        let factor = 1 << min(max(attempt - 1, 0), 16)
        return min(baseDelay * factor, maxDelay)
    }
}

/// A running runtime process.
public protocol RuntimeProcessHandle: Sendable {
    var transport: RuntimeTransport { get }
    func waitForExit() async -> Int32
    func terminate() async
}

public protocol RuntimeLauncher: Sendable {
    func launch(_ configuration: RuntimeLaunchConfiguration) throws -> RuntimeProcessHandle
}

/// Launches the runtime with Foundation `Process` and stdio pipes. Stderr carries shape-only diagnostics:
/// `RuntimeLogForwarder` sends the lines that pass validation to unified logging and drops the rest unlogged.
public struct FoundationRuntimeLauncher: RuntimeLauncher {
    public init() {}

    /// Creates the directory if needed and forces owner-only permissions; refuses a symlink.
    static func preparePrivateDirectory(_ url: URL) throws {
        let manager = FileManager.default
        if let type = try? manager.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType, type == .typeSymbolicLink {
            throw CocoaError(.fileWriteNoPermission)
        }
        try manager.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let owner = try manager.attributesOfItem(atPath: url.path)[.ownerAccountID] as? Int
        guard owner == Int(getuid()) else { throw CocoaError(.fileWriteNoPermission) }
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }

    public func launch(_ configuration: RuntimeLaunchConfiguration) throws -> RuntimeProcessHandle {
        let process = Process()
        process.executableURL = configuration.executableURL
        process.arguments = configuration.arguments
        process.environment = configuration.environment
        if let cwd = configuration.workingDirectory {
            try Self.preparePrivateDirectory(cwd)
            process.currentDirectoryURL = cwd
        }
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        let diagnostics = RuntimeLogForwarder(category: configuration.logCategory)
        stderr.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
            } else {
                diagnostics.ingest(chunk)
            }
        }
        let exit = ExitSignal()
        process.terminationHandler = { finished in Task { await exit.fire(finished.terminationStatus) } }
        try process.run()
        let transport = PipeRuntimeTransport(reading: stdout.fileHandleForReading, writing: stdin.fileHandleForWriting)
        return FoundationRuntimeProcess(process: process, transport: transport, exit: exit)
    }
}

final class FoundationRuntimeProcess: RuntimeProcessHandle, @unchecked Sendable {
    let transport: RuntimeTransport
    private let process: Process
    private let exit: ExitSignal

    init(process: Process, transport: RuntimeTransport, exit: ExitSignal) {
        self.process = process
        self.transport = transport
        self.exit = exit
    }

    func waitForExit() async -> Int32 { await exit.wait() }

    func terminate() async {
        if process.isRunning { process.terminate() }
    }
}

/// One-shot exit status that any number of waiters can await.
public actor ExitSignal {
    private var status: Int32?
    private var waiters: [CheckedContinuation<Int32, Never>] = []

    public init() {}

    public func fire(_ code: Int32) {
        guard status == nil else { return }
        status = code
        for waiter in waiters { waiter.resume(returning: code) }
        waiters.removeAll()
    }

    public func wait() async -> Int32 {
        if let status { return status }
        return await withCheckedContinuation { waiters.append($0) }
    }
}
