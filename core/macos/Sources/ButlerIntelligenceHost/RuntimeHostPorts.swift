import Foundation

/// Where runtime-usable secrets live. `KeychainService` (non-synced macOS Keychain) is the only
/// production implementation; nothing is ever written in plaintext.
public protocol RuntimeSecretStore: Sendable {
    func runtimeSecret(account: String) async throws -> String?
}

/// Cloud-inference consent: separate from learning consent, off by default, generation-tracked.
public struct CloudInferenceConsentState: Sendable, Equatable {
    public let enabled: Bool
    public let generation: Int

    public init(enabled: Bool, generation: Int) {
        self.enabled = enabled
        self.generation = generation
    }

    /// Missing or unreadable consent fails closed.
    public static let off = CloudInferenceConsentState(enabled: false, generation: 0)
}

/// Receives shape-only payloads for the Supervisor (S4), with the model request they served when the runtime
/// said so. The receiver decides whether anything is recorded.
public typealias SupervisorObserver = @Sendable (_ payload: SupervisorEventPayload, _ requestID: String?) async -> Void

public protocol CloudInferenceConsentStore: Sendable {
    func cloudInferenceConsent() async -> CloudInferenceConsentState
}

/// Shape-only audit trail (event type + summary without content, keys, or paths).
public protocol RuntimeAuditSink: Sendable {
    func record(eventType: String, summary: String) async
}

/// Keychain account names shared by Butler for Mac and the developer CLI (`dev_keychain.py`).
public enum RuntimeCredentialAccount {
    public static let service = "com.metacogna.butler"
    public static let langSmithTracing = "langsmith"

    public static func account(for name: String) -> String? {
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789_-")
        guard let first = name.first, first.isASCII, first.isLowercase, name.count <= 32,
              name.allSatisfy({ allowed.contains($0) }) else { return nil }
        switch name {
        case langSmithTracing: return "butler.dev.langsmith.key"
        case "gemini": return "butler.gemini.secret"  // shared with the existing Settings → Gemini field
        default: return "butler.provider.\(name).key"
        }
    }
}
