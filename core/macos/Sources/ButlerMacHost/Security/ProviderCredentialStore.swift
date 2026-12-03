import ButlerIntelligenceHost
import Foundation

/// Provider credentials behind the same per-call `RuntimeSecretStore` seam used by the runtime.
/// Deployment uses the non-synced Keychain; debug development may use dotenv.
public protocol ProviderCredentialStore: RuntimeSecretStore {
    func hasProviderSecret(provider: String) async -> Bool
    func providerSecret(provider: String) async throws -> String?
}
