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
        guard name.range(of: "^[a-z][a-z0-9_-]{0,31}$", options: .regularExpression) != nil else { return nil }
        return name == langSmithTracing ? "butler.dev.langsmith.key" : "butler.provider.\(name).key"
    }
}
