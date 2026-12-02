import ButlerCore
import Foundation

/// Answers `host.credentials.get` (P3.3). Every grant requires cloud-inference consent: the active
/// provider's key, or the LangSmith tracing key when the launch enabled developer tracing (tracing
/// is egress too, so it never runs while consent is off). Decisions are audit-logged by shape only,
/// with repeats collapsed; the key itself is never logged.
public struct CredentialBroker: Sendable {
    public let activeProviders: Set<String>
    public let devTracingEnabled: Bool
    private let store: RuntimeSecretStore
    private let consent: CloudInferenceConsentStore
    private let audit: AuditThrottle?

    public init(activeProviders: Set<String>, devTracingEnabled: Bool = false, store: RuntimeSecretStore,
                consent: CloudInferenceConsentStore, audit: RuntimeAuditSink? = nil) {
        self.activeProviders = activeProviders
        self.devTracingEnabled = devTracingEnabled
        self.store = store
        self.consent = consent
        self.audit = audit.map { AuditThrottle(sink: $0) }
    }

    public init(activeProvider: String, devTracingEnabled: Bool = false, store: RuntimeSecretStore,
                consent: CloudInferenceConsentStore, audit: RuntimeAuditSink? = nil) {
        self.init(activeProviders: [activeProvider], devTracingEnabled: devTracingEnabled, store: store,
                  consent: consent, audit: audit)
    }

    /// The tracing grant follows the launch configuration, so it cannot be enabled independently.
    public init(activeProvider: String, launch: RuntimeLaunchConfiguration, store: RuntimeSecretStore,
                consent: CloudInferenceConsentStore, audit: RuntimeAuditSink? = nil) {
        self.init(activeProviders: [activeProvider], devTracingEnabled: launch.tracing != nil, store: store,
                  consent: consent, audit: audit)
    }

    public init(activeProviders: Set<String>, launch: RuntimeLaunchConfiguration, store: RuntimeSecretStore,
                consent: CloudInferenceConsentStore, audit: RuntimeAuditSink? = nil) {
        self.init(activeProviders: activeProviders, devTracingEnabled: launch.tracing != nil, store: store,
                  consent: consent, audit: audit)
    }

    public func credentials(params: [String: JSONValue]) async throws -> [String: JSONValue] {
        guard params.count == 1, let name = params["provider"]?.stringValue,
              let account = RuntimeCredentialAccount.account(for: name) else {
            throw await refusal(.invalidRequest, "The credential request was not valid.", name: "unknown", outcome: "invalid")
        }
        if name == RuntimeCredentialAccount.langSmithTracing {
            guard devTracingEnabled else {
                throw await refusal(.policyDenied, "Tracing is not enabled for this session.", name: name)
            }
        } else if !activeProviders.contains(name) {
            throw await refusal(.policyDenied, "That provider is not active.", name: name)
        }
        guard await consent.cloudInferenceConsent().enabled else {
            throw await refusal(.policyDenied, "Cloud inference is turned off in Butler's settings.", name: name)
        }
        let keyValue: String?
        do {
            keyValue = try await store.runtimeSecret(account: account)
        } catch {
            throw await refusal(.providerAuth, "Butler couldn't read the key from the Keychain.", name: name, outcome: "keychain_error")
        }
        guard let keyValue, !keyValue.isEmpty else {
            throw await refusal(.providerAuth, "No key is saved for this provider.", name: name, outcome: "missing")
        }
        await audit?.record(eventType: "runtime.credential_access", summary: "provider=\(name) outcome=granted")
        return ["provider": .string(name), "secret": .string(keyValue)]
    }

    private func refusal(_ code: RuntimeErrorCode, _ message: String, name: String, outcome: String = "denied") async -> RuntimeHostError {
        await audit?.record(eventType: "runtime.credential_access", summary: "provider=\(name) outcome=\(outcome)")
        return .runtime(RuntimeErrorPayload(code: code, message: message))
    }
}

/// Which tools a runtime session may *propose* (P3.5). An explicit allow-list (fail closed)
/// intersected with `ToolRegistry`, and nothing while consent is off. Proposals still go through
/// the full gate; this only limits what the model is offered.
public struct PermissionBroker: Sendable {
    /// Tools a model may propose: only those with an executor for model proposals (`ToolProposalBroker`).
    /// New tools are not proposable until added here deliberately with an executor. Excluded on purpose:
    /// navigation (`web.open_url`, Gen 3) and human-only `memory.promote` (ADR-0004).
    public static let modelProposable: Set<String> = ["memory.search", "goals.create", "memory.note.propose"]
    /// Defence in depth on top of the allow-list.
    public static let neverProposable: Set<String> = ["memory.promote", "web.open_url"]
    public static let forbiddenPrefixes = ["email.", "browser.", "payment.", "database.delete", "database.drop", "shell."]

    private let registry: ToolRegistry
    private let consent: CloudInferenceConsentStore

    public init(registry: ToolRegistry, consent: CloudInferenceConsentStore) {
        self.registry = registry
        self.consent = consent
    }

    public func proposableTools() async -> [RuntimeToolDefinition] {
        guard await consent.cloudInferenceConsent().enabled else { return [] }
        return registry.toolsByName.values
            .filter { tool in
                Self.modelProposable.contains(tool.name)
                    && !Self.neverProposable.contains(tool.name)
                    && !Self.forbiddenPrefixes.contains { tool.name.hasPrefix($0) }
            }
            .sorted { $0.name < $1.name }
            .map { RuntimeToolDefinition(name: $0.name, description: $0.description, inputSchema: $0.inputSchema) }
    }

    public func mayPropose(_ toolName: String) async -> Bool {
        await proposableTools().contains { $0.name == toolName }
    }
}

/// Routes `host.*` calls from the runtime. Without a memory or tool broker those methods are refused.
public struct RuntimeHostRouter: RuntimeHostHandler {
    private let credentials: CredentialBroker
    private let memory: MemorySearchBroker?
    private let tools: ToolProposalBroker?

    public init(credentials: CredentialBroker, memory: MemorySearchBroker? = nil, tools: ToolProposalBroker? = nil) {
        self.credentials = credentials
        self.memory = memory
        self.tools = tools
    }

    /// Features to advertise in `runtime.hello`, so the runtime only calls what this host serves.
    public var features: [String] {
        (memory == nil ? [] : ["memory.search"]) + (tools == nil ? [] : ["tool.propose"])
    }

    public func handle(method: RuntimeMethod, params: [String: JSONValue]) async throws -> [String: JSONValue] {
        switch method {
        case .credentialsGet:
            return try await credentials.credentials(params: params)
        case .memorySearch where memory != nil:
            return try await memory!.search(params: params)
        case .toolPropose where tools != nil:
            return try await tools!.propose(params: params)
        default:
            throw RuntimeHostError.runtime(RuntimeErrorPayload(code: .policyDenied, message: "Butler's settings don't allow this request."))
        }
    }
}

/// Applies a cloud-consent change to the running runtime (P3.2): revoking it cancels every
/// in-flight model call (generation bump). New calls are refused by `CredentialBroker`.
public struct CloudInferenceRevocation: Sendable {
    private let supervisor: RuntimeSupervisor

    public init(supervisor: RuntimeSupervisor) {
        self.supervisor = supervisor
    }

    public func consentChanged(to state: CloudInferenceConsentState) async {
        guard !state.enabled else { return }
        await supervisor.bumpGeneration()
    }
}

/// Collapses repeated identical audit records (e.g. a runtime retry-storming credentials) so the
/// audit store cannot be flooded; the first occurrence in each window is always recorded.
actor AuditThrottle {
    private let sink: RuntimeAuditSink
    private let window: Duration
    private var lastRecorded: [String: ContinuousClock.Instant] = [:]
    private var suppressed: [String: Int] = [:]

    init(sink: RuntimeAuditSink, window: Duration = .seconds(60)) {
        self.sink = sink
        self.window = window
    }

    func record(eventType: String, summary: String) async {
        let key = eventType + "|" + summary
        let now = ContinuousClock.now
        if let last = lastRecorded[key], now - last < window {
            suppressed[key, default: 0] += 1
            return
        }
        let repeats = suppressed.removeValue(forKey: key) ?? 0
        lastRecorded[key] = now
        await sink.record(eventType: eventType, summary: repeats > 0 ? "\(summary) repeats=\(repeats)" : summary)
    }
}
