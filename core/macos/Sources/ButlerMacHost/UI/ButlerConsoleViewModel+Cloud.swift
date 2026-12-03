import ButlerCore
import ButlerIntelligenceHost
import Foundation

/// Cloud-inference consent and provider key management (P3.1, P3.2).
/// The key goes straight from the field into the Keychain; it is never logged or kept in state.
extension ButlerConsoleViewModel {
    static let cloudProvider = "anthropic"

    public func refreshCloudInferenceState() async {
        let consent = await keychain.cloudInferenceConsent()
        cloudInferenceEnabled = consent.enabled
        cloudConsentGeneration = consent.generation
        hasAnthropicCredential = await providerCredentials.hasProviderSecret(provider: Self.cloudProvider)
    }

    /// Development credentials come from `.env`/`.env.development` and are intentionally read-only
    /// in the UI; editing a Keychain item would not affect the active runtime process.
    public var usesDevelopmentDotenv: Bool { environment == .development }

    /// LangSmith configuration from the same dotenv file that supplies development credentials.
    /// Deployment builds return nil; tracing stays a developer-only capability (ADR-0018).
    public var developmentTracingOptions: LangSmithTracingOptions? {
        (providerCredentials as? DotenvCredentialStore)?.tracingOptions
    }

    public func setCloudInferenceEnabled(_ enabled: Bool) async {
        do {
            let state = try await keychain.setCloudInferenceEnabled(enabled)
            cloudInferenceEnabled = state.enabled
            cloudConsentGeneration = state.generation
            await intelligenceRuntime?.refresh()  // off: cancels in-flight runtime work, then stops it
            await supervisor?.refresh()  // the Supervisor needs the same consent
            await recordCloudAudit(
                eventType: enabled ? "consent.cloud_inference_enabled" : "consent.cloud_inference_disabled",
                summary: "Cloud inference \(enabled ? "enabled" : "disabled") (cloudConsentGeneration=\(state.generation))"
            )
            statusBanner = enabled ? ButlerCopy.cloudStatusOn : ButlerCopy.cloudStatusOff
        } catch {
            statusBanner = "Couldn't update cloud model consent"
        }
    }

    public func saveAnthropicCredential() async {
        guard !usesDevelopmentDotenv else {
            statusBanner = "Development credentials are loaded from .env"
            anthropicKeyInput = ""
            return
        }
        let candidate = anthropicKeyInput
        anthropicKeyInput = ""  // never keep the key in view state, even on failure
        do {
            try await keychain.saveProviderSecret(candidate, provider: Self.cloudProvider)
            hasAnthropicCredential = true
            await recordCloudAudit(eventType: "credential.saved", summary: "Saved provider key (provider=anthropic)")
            await intelligenceRuntime?.refresh()
            statusBanner = ButlerCopy.cloudKeySaved
        } catch {
            statusBanner = "That key couldn't be saved. Check it has no spaces and try again."
        }
    }

    public func removeAnthropicCredential() async {
        guard !usesDevelopmentDotenv else {
            statusBanner = "Development credentials are controlled by .env"
            return
        }
        do {
            try await keychain.deleteProviderSecret(provider: Self.cloudProvider)
            hasAnthropicCredential = false
            await recordCloudAudit(eventType: "credential.removed", summary: "Removed provider key (provider=anthropic)")
            await intelligenceRuntime?.refresh()
            statusBanner = ButlerCopy.cloudKeyMissing
        } catch {
            statusBanner = "Couldn't remove the key from the Keychain"
        }
    }

    /// Which fast model handles quick tasks (Haiku or Gemini Flash). Restarts the runtime if needed.
    public func setCloudFastProvider(_ provider: String) async {
        guard ["anthropic", "gemini"].contains(provider) else { return }
        cloudFastProvider = provider
        intelligenceRuntime?.fastProvider = provider
        await intelligenceRuntime?.refresh()
    }

    private func recordCloudAudit(eventType: String, summary: String) async {
        try? await store.appendAuditEvent(AuditEvent(
            eventID: UUID().uuidString,
            timestamp: ISO8601DateFormatter().string(from: Date()),
            eventType: eventType,
            actor: "user",
            summary: summary
        ))
        auditEvents = (try? await store.listAuditEvents()) ?? auditEvents
    }
}
