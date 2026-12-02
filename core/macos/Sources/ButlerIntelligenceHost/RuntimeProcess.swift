import Foundation

/// How to launch the runtime. The environment is always scrubbed to an allow-list: provider
/// keys never travel through env or argv (ADR-0001); they come over `host.credentials.get`.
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
    /// `tracing` enables developer-only LangSmith tracing (ADR-0005); it is never set in release builds.
    public static func developmentUV(
        uvExecutable: URL,
        intelligencePackage: URL,
        provider: String,
        hostVersion: String,
        extraArguments: [String] = [],
        tracing: LangSmithTracingOptions? = nil,
        inheritedEnvironment: [String: String] = ProcessInfo.processInfo.environment
    ) -> RuntimeLaunchConfiguration {
        let extras = tracing == nil ? [] : ["--extra", "tracing"]
        return RuntimeLaunchConfiguration(
            executableURL: uvExecutable,
            arguments: ["run", "--project", intelligencePackage.path, "--quiet"] + extras
                + ["python", "-m", "butler_runtime", "--provider", provider]
                + (tracing?.arguments ?? []) + extraArguments,
            workingDirectory: intelligencePackage,
            inheritedEnvironment: inheritedEnvironment,
            hostVersion: hostVersion
        )
    }

    /// Common uv install locations; nil when uv is not installed.
    public static func locateUV(fileManager: FileManager = .default, home: String = NSHomeDirectory()) -> URL? {
        ["\(home)/.local/bin/uv", "/opt/homebrew/bin/uv", "/usr/local/bin/uv", "\(home)/.cargo/bin/uv"]
            .first { fileManager.isExecutableFile(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }
}

/// Developer-only LangSmith tracing of model calls (ADR-0005). The key stays in an owner-only file;
/// only its path is passed. Content (prompts, completions) is excluded unless `includeContent`.
public struct LangSmithTracingOptions: Sendable, Equatable {
    public var project: String
    public var keyFile: URL
    public var endpoint: URL?
    public var workspaceID: UUID?
    public var includeContent: Bool

    public init(project: String, keyFile: URL, endpoint: URL? = nil, workspaceID: UUID? = nil, includeContent: Bool = false) {
        self.project = project
        self.keyFile = keyFile
        self.endpoint = endpoint
        self.workspaceID = workspaceID
        self.includeContent = includeContent
    }

    public var arguments: [String] {
        var args = ["--langsmith-project", project, "--langsmith-key-file", keyFile.path]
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

/// Launches the runtime with Foundation `Process` and stdio pipes. Stderr is drained and
/// discarded here (it carries shape-only diagnostics; Butler never logs runtime content).
public struct FoundationRuntimeLauncher: RuntimeLauncher {
    public init() {}

    public func launch(_ configuration: RuntimeLaunchConfiguration) throws -> RuntimeProcessHandle {
        let process = Process()
        process.executableURL = configuration.executableURL
        process.arguments = configuration.arguments
        process.environment = configuration.environment
        if let cwd = configuration.workingDirectory { process.currentDirectoryURL = cwd }
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        stderr.fileHandleForReading.readabilityHandler = { handle in
            if handle.availableData.isEmpty { handle.readabilityHandler = nil }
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
