import ButlerCore
import ButlerIntelligenceHost
@testable import ButlerMacHostKit
import CryptoKit
import Foundation
import Testing

/// Real Keychain items under a throwaway service; every test removes what it created.
@Suite(.serialized) struct CloudInferenceHostTests {
    private static let placeholder = "placeholder-not-a-real-credential"

    private func makeKeychain() -> KeychainService {
        KeychainService(service: "com.metacogna.butler.cloudtests.\(UUID().uuidString)")
    }

    private func cleanUp(_ keychain: KeychainService) async {
        try? await keychain.deleteProviderSecret(provider: "anthropic")
        try? await keychain.deleteSecret(account: KeychainService.cloudConsentAccount)
    }

    @Test func consentIsOffByDefaultAndRevocationBumpsTheGeneration() async throws {
        let keychain = makeKeychain()
        #expect(await keychain.cloudInferenceConsent() == .off)
        let on = try await keychain.setCloudInferenceEnabled(true)
        #expect(on == CloudInferenceConsentState(enabled: true, generation: 1))
        let off = try await keychain.setCloudInferenceEnabled(false)
        #expect(off == CloudInferenceConsentState(enabled: false, generation: 2))
        #expect(await keychain.cloudInferenceConsent() == off)
        await cleanUp(keychain)
    }

    @Test func providerKeysAreValidatedAndStoredUnderTheSharedAccount() async throws {
        let keychain = makeKeychain()
        await #expect(throws: KeychainService.ProviderKeyError.invalidKey) {
            try await keychain.saveProviderSecret("has a space", provider: "anthropic")
        }
        await #expect(throws: KeychainService.ProviderKeyError.invalidKey) {
            try await keychain.saveProviderSecret("   ", provider: "anthropic")
        }
        await #expect(throws: KeychainService.ProviderKeyError.unknownProvider) {
            try await keychain.saveProviderSecret(Self.placeholder, provider: "Not Valid")
        }
        try await keychain.saveProviderSecret("  \(Self.placeholder)\n", provider: "anthropic")
        #expect(await keychain.hasProviderSecret(provider: "anthropic"))
        #expect(try await keychain.runtimeSecret(account: "butler.provider.anthropic.key") == Self.placeholder)
        try await keychain.deleteProviderSecret(provider: "anthropic")
        #expect(await !keychain.hasProviderSecret(provider: "anthropic"))
        await cleanUp(keychain)
    }

    @Test func brokerOverRealKeychainHonoursConsent() async throws {
        let keychain = makeKeychain()
        try await keychain.saveProviderSecret(Self.placeholder, provider: "anthropic")
        let broker = CredentialBroker(activeProvider: "anthropic", store: keychain, consent: keychain)
        do {
            _ = try await broker.credentials(params: ["provider": .string("anthropic")])
            Issue.record("consent is off by default")
        } catch RuntimeHostError.runtime(let payload) {
            #expect(payload.code == .policyDenied)
        }
        try await keychain.setCloudInferenceEnabled(true)
        let granted = try await broker.credentials(params: ["provider": .string("anthropic")])
        #expect(granted["secret"] == .string(Self.placeholder))
        await cleanUp(keychain)
    }

    @MainActor
    @Test func viewModelSavesKeyWithoutKeepingItAndAuditsConsentChanges() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("butler-cloud-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let keychain = makeKeychain()
        let store = try EncryptedStore(directoryURL: tempDir, encryptionKey: SymmetricKey(size: .bits256))
        let vm = ButlerConsoleViewModel(
            controller: Controller(clock: SystemClock()), store: store, keychain: keychain,
            notesConnector: LocalMarkdownNotesConnector(), projectsDB: LocalProjectsDatabaseConnector(store: store)
        )
        await vm.refreshCloudInferenceState()
        #expect(!vm.cloudInferenceEnabled && !vm.hasAnthropicCredential)

        vm.anthropicKeyInput = "bad key with spaces"
        await vm.saveAnthropicCredential()
        #expect(vm.anthropicKeyInput.isEmpty && !vm.hasAnthropicCredential)

        vm.anthropicKeyInput = Self.placeholder
        await vm.saveAnthropicCredential()
        #expect(vm.anthropicKeyInput.isEmpty && vm.hasAnthropicCredential)

        await vm.setCloudInferenceEnabled(true)
        await vm.setCloudInferenceEnabled(false)
        #expect(!vm.cloudInferenceEnabled && vm.cloudConsentGeneration == 2)

        await vm.removeAnthropicCredential()
        #expect(!vm.hasAnthropicCredential)

        let audit = try await store.listAuditEvents()
        let types = Set(audit.map(\.eventType))
        #expect(types.isSuperset(of: ["credential.saved", "credential.removed",
                                      "consent.cloud_inference_enabled", "consent.cloud_inference_disabled"]))
        #expect(!audit.contains { $0.summary.contains(Self.placeholder) })
        await cleanUp(keychain)
    }
}
