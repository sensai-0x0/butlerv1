import ButlerCore
import ButlerIntelligenceHost
import Foundation
import os

private let runtimeLogger = Logger(subsystem: "com.metacogna.butler", category: "intelligence-runtime")

/// Owns the intelligence runtime's lifecycle for the app (P4 wiring). The runtime runs only while
/// cloud consent is on and at least one provider key is saved; the set of providers with keys
/// is passed at launch so complexity routing only ever picks a model Butler can authorise.
@MainActor
public final class IntelligenceRuntimeController: ObservableObject {
    public enum Status: Equatable, Sendable {
        case off(Reason)
        case starting
        case ready(providers: [String])
        case failed(String)

        public enum Reason: String, Sendable { case consentOff, noKey, unavailableInThisBuild }
    }

    /// Builds the launch configuration for a provider set; nil when this build cannot run the runtime.
    public typealias ConfigurationFactory = @Sendable (_ providers: [String], _ fastProvider: String)
        -> RuntimeLaunchConfiguration?

    public static let fastProviderKey = "butler.cloud.fastProvider"

    @Published public private(set) var status: Status = .off(.consentOff)
    @Published public var fastProvider: String {
        didSet { defaults.set(fastProvider, forKey: Self.fastProviderKey) }
    }

    private let keychain: KeychainService
    private let providerCredentials: any ProviderCredentialStore
    private let audit: RuntimeAuditSink?
    private let memory: MemoryIndexPort?
    private let goals: SuggestedGoalProposalSink?
    private let lessons: LessonProposalSink?
    private let toolStore: StorePort?
    private let callObserver: RuntimeCallObserver?
    private let registry = ToolRegistry()
    private let launcher: RuntimeLauncher
    private let configuration: ConfigurationFactory
    private let defaults: UserDefaults
    private var supervisor: RuntimeSupervisor?
    private var running: (providers: [String], fast: String, bundle: URL?)?
    /// The approved behaviour bundle the runtime runs (`--bundle`, ADR-0022); nil runs the built-in default.
    /// Only `SupervisorGovernor` sets it, after Touch ID approval or for a pre-authorised rollback.
    public private(set) var bundlePath: URL?
    /// The bundle version the running runtime reported at hello: what Butler actually runs (S9 governance).
    public private(set) var activeBundleVersion: String?
    /// Shape-only host-call observations for the Supervisor (S4); applies from the next runtime start.
    public var supervisorObserver: SupervisorObserver?

    public init(keychain: KeychainService, audit: RuntimeAuditSink?, launcher: RuntimeLauncher = FoundationRuntimeLauncher(),
                providerCredentials: (any ProviderCredentialStore)? = nil,
                tracing: LangSmithTracingOptions? = nil,
                runtimeLogLevel: AppConfig.LogLevel? = nil,
                configuration: ConfigurationFactory? = nil,
                defaults: UserDefaults = .standard, memory: MemoryIndexPort? = nil, goals: SuggestedGoalProposalSink? = nil,
                toolStore: StorePort? = nil, callObserver: RuntimeCallObserver? = nil, lessons: LessonProposalSink? = nil) {
        self.lessons = lessons
        self.callObserver = callObserver
        self.keychain = keychain
        self.providerCredentials = providerCredentials ?? keychain
        self.audit = audit
        self.memory = memory
        self.goals = goals
        self.toolStore = toolStore
        self.launcher = launcher
        self.configuration = configuration ?? Self.developmentConfiguration(tracing: tracing, logLevel: runtimeLogLevel)
        self.defaults = defaults
        self.fastProvider = defaults.string(forKey: Self.fastProviderKey) ?? "anthropic"
    }

    /// LLM port for existing features; nil until the runtime is ready.
    public var llmClient: LLMClientPort? {
        guard case .ready = status, let supervisor else { return nil }
        return RuntimeLLMClient(supervisor: supervisor)
    }

    /// Tools offered to the model for this session (allow-list ∩ registry, nothing without consent).
    public func proposableTools() async -> [RuntimeToolDefinition] {
        guard case .ready = status, memory != nil, goals != nil else { return [] }
        let tools = await PermissionBroker(registry: registry, consent: keychain).proposableTools()
        // Lessons are learning: offered only with a lesson sink and the separate, off-by-default learning opt-in.
        let learning = lessons != nil ? await keychain.isLearningEnabled() : false
        return Self.offered(tools, learning: learning)
    }

    /// `memory.note.propose` is learning: offered only when the person has turned learning on (ADR-0021).
    nonisolated static func offered(_ tools: [RuntimeToolDefinition], learning: Bool) -> [RuntimeToolDefinition] {
        tools.filter { $0.name != "memory.note.propose" || learning }
    }

    public func connection() async throws -> RuntimeConnection {
        guard let supervisor else { throw RuntimeHostError.notRunning }
        return try await supervisor.activeConnection()
    }

    /// Reconciles the runtime with consent and keys. Safe to call after any change.
    public func refresh() async {
        let consent = await keychain.cloudInferenceConsent()
        var providers: [String] = []
        if await providerCredentials.hasProviderSecret(provider: "anthropic") { providers.append("anthropic") }
        if await providerCredentials.hasProviderSecret(provider: "gemini") { providers.append("gemini") }
        let fast = providers.contains(fastProvider) ? fastProvider : (providers.first ?? "anthropic")

        guard consent.enabled else { return await stop(reason: .consentOff, revoking: true) }
        guard !providers.isEmpty else { return await stop(reason: .noKey, revoking: false) }
        if let running, running.providers == providers, running.fast == fast, running.bundle == bundlePath,
           case .ready = status { return }
        guard var launch = configuration(providers, fast) else {
            return await stop(reason: .unavailableInThisBuild, revoking: false)
        }
        if let bundlePath { launch.arguments += ["--bundle", bundlePath.path] }
        await stopSupervisor(revoking: false)
        status = .starting
        let broker = CredentialBroker(activeProviders: Set(providers), launch: launch, store: providerCredentials,
                                      consent: keychain, audit: audit)
        let router = RuntimeHostRouter(
            credentials: broker,
            memory: memory.map { MemorySearchBroker(index: $0, consent: keychain, observe: supervisorObserver) },
            tools: memory.flatMap { index in goals.map { sink in
                ToolProposalBroker(permissions: PermissionBroker(registry: registry, consent: keychain), registry: registry,
                                   memory: index, goals: sink, lessons: lessons, store: toolStore, clock: SystemClock(),
                                   observe: supervisorObserver)
            } }
        )
        let next = RuntimeSupervisor(configuration: launch, launcher: launcher, hostHandler: router,
                                     hostFeatures: router.features, observer: callObserver)
        supervisor = next
        do {
            try await next.start()
            running = (providers, fast, bundlePath)
            activeBundleVersion = await next.bundleVersion
            status = .ready(providers: providers)
        } catch {
            runtimeLogger.error("intelligence runtime failed to start")
            supervisor = nil
            running = nil
            activeBundleVersion = nil
            status = .failed("The assistant runtime couldn't start.")
        }
    }

    /// Restart the runtime on another bundle (or the default). Throws if it does not come back ready, so the
    /// caller can restore the previous bundle.
    /// Choose the bundle the next start uses, without starting (at launch, before the first refresh).
    public func prepareBundle(_ url: URL?) {
        bundlePath = url
    }

    public func useBundle(_ url: URL?) async throws {
        bundlePath = url
        await refresh()
        guard case .ready = status else { throw RuntimeHostError.protocolViolation("the runtime did not start on the bundle") }
    }

    public func shutdown() async {
        await stopSupervisor(revoking: false)
    }

    private func stop(reason: Status.Reason, revoking: Bool) async {
        await stopSupervisor(revoking: revoking)
        status = .off(reason)
    }

    private func stopSupervisor(revoking: Bool) async {
        guard let current = supervisor else { return }
        if revoking { await current.bumpGeneration() }  // cancel in-flight calls before anything else
        await current.shutdown()
        supervisor = nil
        running = nil
        activeBundleVersion = nil
    }

    // MARK: - Launch configuration (D2: developer builds run the package from the source tree)

    public nonisolated static func developmentConfiguration(tracing: LangSmithTracingOptions? = nil,
                                                            logLevel: AppConfig.LogLevel? = nil)
        -> ConfigurationFactory {
        { providers, fastProvider in
            #if DEBUG
            guard let uv = RuntimeLaunchConfiguration.locateUV() else { return nil }
            let package = ProcessInfo.processInfo.environment["BUTLER_RUNTIME_PACKAGE"].map(URL.init(fileURLWithPath:))
                ?? URL(fileURLWithPath: #filePath)  // …/core/macos/Sources/ButlerMacHost/Intelligence/<file>
                    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                    .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("intelligence")
            guard FileManager.default.fileExists(atPath: package.appendingPathComponent("pyproject.toml").path) else { return nil }
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
            return RuntimeLaunchConfiguration.developmentUV(
                uvExecutable: uv, intelligencePackage: package, provider: "cloud", hostVersion: version,
                cloudProviders: providers, fastProvider: fastProvider, tracing: tracing,
                logLevel: logLevel?.rawValue
            )
            #else
            return nil  // packaging inside the signed app is decision D2
            #endif
        }
    }
}

/// Audit sink backed by the encrypted store (shape-only summaries).
public struct StoreRuntimeAuditSink: RuntimeAuditSink {
    private let store: EncryptedStore

    public init(store: EncryptedStore) { self.store = store }

    public func record(eventType: String, summary: String) async {
        try? await store.appendAuditEvent(AuditEvent(
            eventID: UUID().uuidString, timestamp: ISO8601DateFormatter().string(from: Date()),
            eventType: eventType, actor: "runtime", summary: summary
        ))
    }
}
