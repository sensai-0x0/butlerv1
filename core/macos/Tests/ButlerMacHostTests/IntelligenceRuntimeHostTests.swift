import ButlerCore
import ButlerIntelligenceHost
@testable import ButlerMacHostKit
import CryptoKit
import Foundation
import Testing

/// App-level wiring of the intelligence runtime against the real Python runtime (fake provider)
/// and a throwaway Keychain service. Skipped when uv is not installed.
@MainActor
@Suite(.serialized, .enabled(if: RuntimeLaunchConfiguration.locateUV() != nil, "uv is not installed"))
struct IntelligenceRuntimeHostTests {
    nonisolated static let package = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("intelligence")
    static let placeholder = "placeholder-not-a-real-credential"

    nonisolated static func fakeConfiguration(providers: [String], fast: String) -> RuntimeLaunchConfiguration? {
        var config = RuntimeLaunchConfiguration.developmentUV(
            uvExecutable: RuntimeLaunchConfiguration.locateUV()!, intelligencePackage: package, provider: "fake",
            hostVersion: "host-test")
        config.helloTimeout = .seconds(120)
        return config
    }

    func makeController() -> (IntelligenceRuntimeController, KeychainService, UserDefaults) {
        let keychain = KeychainService(service: "com.metacogna.butler.rttests.\(UUID().uuidString)")
        let defaults = UserDefaults(suiteName: "butler.rttests.\(UUID().uuidString)")!
        let controller = IntelligenceRuntimeController(keychain: keychain, audit: nil,
                                                       configuration: Self.fakeConfiguration, defaults: defaults)
        return (controller, keychain, defaults)
    }

    func cleanUp(_ keychain: KeychainService) async {
        try? await keychain.deleteProviderSecret(provider: "anthropic")
        try? await keychain.deleteSecret(account: KeychainService.cloudConsentAccount)
    }

    @Test func runtimeFollowsConsentAndKeys() async throws {
        let (controller, keychain, _) = makeController()
        await controller.refresh()
        #expect(controller.status == .off(.consentOff))
        try await keychain.setCloudInferenceEnabled(true)
        await controller.refresh()
        #expect(controller.status == .off(.noKey))
        try await keychain.saveProviderSecret(Self.placeholder, provider: "anthropic")
        await controller.refresh()
        #expect(controller.status == .ready(providers: ["anthropic"]))
        #expect(controller.llmClient != nil)
        _ = try await controller.connection()
        try await keychain.setCloudInferenceEnabled(false)
        await controller.refresh()
        #expect(controller.status == .off(.consentOff))
        #expect(controller.llmClient == nil)
        await #expect(throws: RuntimeHostError.notRunning) { _ = try await controller.connection() }
        await cleanUp(keychain)
    }

    @Test func unavailableBuildReportsItAndPreferenceIsRemembered() async throws {
        let keychain = KeychainService(service: "com.metacogna.butler.rttests.\(UUID().uuidString)")
        let defaults = UserDefaults(suiteName: "butler.rttests.\(UUID().uuidString)")!
        try await keychain.setCloudInferenceEnabled(true)
        try await keychain.saveProviderSecret(Self.placeholder, provider: "anthropic")
        let controller = IntelligenceRuntimeController(keychain: keychain, audit: nil, configuration: { _, _ in nil },
                                                       defaults: defaults)
        await controller.refresh()
        #expect(controller.status == .off(.unavailableInThisBuild))
        controller.fastProvider = "gemini"
        #expect(defaults.string(forKey: IntelligenceRuntimeController.fastProviderKey) == "gemini")
        await cleanUp(keychain)
    }

    @Test func conversationStreamsAndPersistsOnlyWhenSaved() async throws {
        let (controller, keychain, defaults) = makeController()
        try await keychain.setCloudInferenceEnabled(true)
        try await keychain.saveProviderSecret(Self.placeholder, provider: "anthropic")
        await controller.refresh()
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("butler-conv-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = try EncryptedStore(directoryURL: tempDir, encryptionKey: SymmetricKey(size: .bits256))
        let conversation = ConversationViewModel(store: store, defaults: defaults) { try await controller.connection() }

        conversation.input = "hello there"
        conversation.send()
        let finished = await waitOnMain(seconds: 30) { conversation.transcript.turns.last?.state == .complete }
        #expect(finished)
        let answer = try #require(conversation.transcript.turns.last)
        #expect(answer.text == "You said: hello there" && answer.model == "fake-fast")

        try await Task.sleep(for: .milliseconds(100))
        var records = try await store.listConversations()
        #expect(records.count == 1 && records[0].saved == false && records[0].title == nil)
        #expect(try await store.listConversationTurns(conversationID: conversation.transcript.id).isEmpty)

        await conversation.save()
        records = try await store.listConversations()
        #expect(records[0].saved && records[0].title == "hello there")
        #expect(try await store.listConversationTurns(conversationID: conversation.transcript.id).count == 2)

        let id = conversation.transcript.id
        await conversation.forget()
        #expect(try await store.listConversations().isEmpty)
        #expect(try await store.listConversationTurns(conversationID: id).isEmpty)
        #expect(conversation.transcript.turns.isEmpty && conversation.transcript.id != id)

        await controller.shutdown()
        await cleanUp(keychain)
    }

    /// P5 end to end: the runtime asks this host for memory (advertised in hello) and the answer
    /// comes back with the sources it was given.
    @Test func answersCarrySourcesFromHostMemory() async throws {
        let keychain = KeychainService(service: "com.metacogna.butler.rttests.\(UUID().uuidString)")
        let defaults = UserDefaults(suiteName: "butler.rttests.\(UUID().uuidString)")!
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("butler-src-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = try EncryptedStore(directoryURL: tempDir, encryptionKey: SymmetricKey(size: .bits256))
        let record = ConversationRecord(id: "c1", createdAtMs: 1, updatedAtMs: 1, saved: true, title: "Pricing decision")
        try await store.saveConversation(record)
        try await store.replaceConversationTurns([ConversationTurnRecord(id: "t", conversationID: "c1", atMs: 1, role: .assistant,
                                                                         text: "We chose annual pricing.")], for: record)
        let goals = SuggestedGoalCenter(store: store)
        let controller = IntelligenceRuntimeController(
            keychain: keychain, audit: nil, configuration: Self.fakeConfiguration, defaults: defaults,
            memory: LocalMemoryIndex(store: store, notes: LocalMarkdownNotesConnector()), goals: goals, toolStore: store)
        try await keychain.setCloudInferenceEnabled(true)
        try await keychain.saveProviderSecret(Self.placeholder, provider: "anthropic")
        await controller.refresh()
        #expect(await controller.proposableTools().map(\.name).sorted() == ["goals.create", "memory.search"])

        let conversation = ConversationViewModel(store: nil, defaults: defaults) { try await controller.connection() }
        conversation.input = "what did we decide about pricing"
        conversation.send()
        let finished = await waitOnMain(seconds: 30) { conversation.transcript.turns.last?.state == .complete }
        #expect(finished)
        let answer = try #require(conversation.transcript.turns.last)
        #expect(answer.sources.map(\.sourceRef) == ["conversation:c1"])
        #expect(answer.sources.first?.title == "Pricing decision" && answer.tier == "fast")
        await controller.shutdown()
        await cleanUp(keychain)
    }

    @Test func softBudgetWarnsAfterTheLimit() async throws {
        let (controller, keychain, defaults) = makeController()
        defaults.set(1, forKey: ConversationViewModel.softBudgetKey)
        try await keychain.setCloudInferenceEnabled(true)
        try await keychain.saveProviderSecret(Self.placeholder, provider: "anthropic")
        await controller.refresh()
        let conversation = ConversationViewModel(store: nil, defaults: defaults) { try await controller.connection() }
        conversation.input = "count my tokens"
        conversation.send()
        let warned = await waitOnMain(seconds: 30) { conversation.budgetExceeded }
        #expect(warned)
        await controller.shutdown()
        await cleanUp(keychain)
    }
}

/// Polls main-actor state until `condition` holds or `seconds` pass.
@MainActor
private func waitOnMain(seconds: Double, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return condition()
}
