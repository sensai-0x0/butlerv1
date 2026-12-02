import ButlerCore
import Foundation

/// Answers `host.credentials.get` (P3.3). Grants a key only for the active provider while cloud
/// consent is on, or the LangSmith tracing key when developer tracing was enabled at launch.
/// Every decision is audit-logged by shape only; the key itself is never logged.
public struct CredentialBroker: Sendable {
    public let activeProvider: String
    public let devTracingEnabled: Bool
    private let store: RuntimeSecretStore
    private let consent: CloudInferenceConsentStore
    private let audit: RuntimeAuditSink?

    public init(activeProvider: String, devTracingEnabled: Bool = false, store: RuntimeSecretStore,
                consent: CloudInferenceConsentStore, audit: RuntimeAuditSink? = nil) {
        self.activeProvider = activeProvider
        self.devTracingEnabled = devTracingEnabled
        self.store = store
        self.consent = consent
        self.audit = audit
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
        } else {
            guard name == activeProvider else {
                throw await refusal(.policyDenied, "That provider is not active.", name: name)
            }
            guard await consent.cloudInferenceConsent().enabled else {
                throw await refusal(.policyDenied, "Cloud inference is turned off in Butler's settings.", name: name)
            }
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

/// Which tools a runtime session may *propose* (P3.5). Derived from `ToolRegistry` + consent.
/// Proposals still go through the full gate; this only limits what the model is offered.
public struct PermissionBroker: Sendable {
    /// Human-only or out-of-scope capabilities that are never offered to a model (ADR-0004).
    public static let neverProposable: Set<String> = ["memory.promote"]
    public static let forbiddenPrefixes = ["email.send", "browser.navigate", "payment.", "database.delete", "shell.exec"]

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
                !Self.neverProposable.contains(tool.name)
                    && !Self.forbiddenPrefixes.contains { tool.name.hasPrefix($0) }
            }
            .sorted { $0.name < $1.name }
            .map { RuntimeToolDefinition(name: $0.name, description: $0.description, inputSchema: $0.inputSchema) }
    }

    public func mayPropose(_ toolName: String) async -> Bool {
        await proposableTools().contains { $0.name == toolName }
    }
}

/// Routes `host.*` calls from the runtime. Memory search and tool proposals stay denied until P5.
public struct RuntimeHostRouter: RuntimeHostHandler {
    private let credentials: CredentialBroker

    public init(credentials: CredentialBroker) {
        self.credentials = credentials
    }

    public func handle(method: RuntimeMethod, params: [String: JSONValue]) async throws -> [String: JSONValue] {
        switch method {
        case .credentialsGet:
            return try await credentials.credentials(params: params)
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
