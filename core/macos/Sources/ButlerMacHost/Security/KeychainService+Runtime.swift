import ButlerIntelligenceHost
import Foundation

/// Runtime credentials and cloud-inference consent (P3.1, P3.2). Everything lives in the
/// non-synced macOS Keychain; nothing is written in plaintext.
extension KeychainService: ProviderCredentialStore, CloudInferenceConsentStore {
    public static let cloudConsentAccount = "butler.consent.cloud_inference"
    static let maxKeyLength = 4096

    public enum ProviderKeyError: Error, Equatable, Sendable {
        case unknownProvider
        case invalidKey
    }

    private struct CloudConsentMarker: Codable {
        var enabled: Bool
        var generation: Int
    }

    // MARK: RuntimeSecretStore

    public func runtimeSecret(account: String) async throws -> String? {
        try loadSecret(account: account)
    }

    public func providerSecret(provider: String) async throws -> String? {
        guard let account = RuntimeCredentialAccount.account(for: provider) else { return nil }
        return try loadSecret(account: account)
    }

    // MARK: Provider keys

    /// Trims and validates the key, then stores it. Whitespace inside a key is rejected.
    public func saveProviderSecret(_ value: String, provider: String) throws {
        guard let account = RuntimeCredentialAccount.account(for: provider) else { throw ProviderKeyError.unknownProvider }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= Self.maxKeyLength,
              trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            throw ProviderKeyError.invalidKey
        }
        try saveSecret(trimmed, account: account)
    }

    public func deleteProviderSecret(provider: String) throws {
        guard let account = RuntimeCredentialAccount.account(for: provider) else { throw ProviderKeyError.unknownProvider }
        try deleteSecret(account: account)
    }

    public func hasProviderSecret(provider: String) -> Bool {
        guard let account = RuntimeCredentialAccount.account(for: provider) else { return false }
        return (try? hasSecret(account: account)) ?? false
    }

    // MARK: CloudInferenceConsentStore

    /// Missing or unreadable marker fails closed (off).
    public func cloudInferenceConsent() async -> CloudInferenceConsentState {
        guard let raw = try? loadSecret(account: Self.cloudConsentAccount),
              let marker = try? JSONDecoder().decode(CloudConsentMarker.self, from: Data(raw.utf8)) else {
            return .off
        }
        return CloudInferenceConsentState(enabled: marker.enabled, generation: marker.generation)
    }

    /// Turning consent off bumps the generation so in-flight work started under it is invalidated.
    @discardableResult
    public func setCloudInferenceEnabled(_ enabled: Bool) async throws -> CloudInferenceConsentState {
        let current = await cloudInferenceConsent()
        let generation = enabled ? max(current.generation, 1) : current.generation + 1
        let marker = CloudConsentMarker(enabled: enabled, generation: generation)
        let json = String(decoding: try JSONEncoder().encode(marker), as: UTF8.self)
        try saveSecret(json, account: Self.cloudConsentAccount)
        return CloudInferenceConsentState(enabled: enabled, generation: generation)
    }
}
