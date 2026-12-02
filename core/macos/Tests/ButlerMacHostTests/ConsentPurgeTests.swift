import ButlerCore
@testable import ButlerMacHostKit
import CryptoKit
import Foundation
import Testing

@MainActor
@Suite("Consent revocation forgets on the Mac")
struct ConsentPurgeTests {
    @Test("turning learning off in Chrome purges learned corrections on the Mac")
    func learningOffFromChromePurges() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("butler-consent-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try EncryptedStore(directoryURL: dir, encryptionKey: SymmetricKey(size: .bits256))
        let viewModel = ButlerConsoleViewModel(
            controller: Controller(clock: SystemClock()),
            store: store,
            keychain: KeychainService(service: "com.metacogna.butler.tests.\(UUID().uuidString)"),
            notesConnector: LocalMarkdownNotesConnector(),
            projectsDB: LocalProjectsDatabaseConnector(store: store)
        )
        viewModel.learningEnabled = true
        try await store.appendLearningSignal(LearningSignal(
            signalID: "sig_1", runID: "run_1", workflowID: nil, stepID: "step_5",
            field: "Owner", modelOutput: "Ana", userCorrection: "Sam",
            correctionType: .edit, lesson: "User edited Owner", createdAt: "2026-12-02T00:00:00Z"
        ))
        #expect(try await store.listLearningSignals().count == 1)

        await viewModel.syncConsentFromBridge(enabled: true, learningEnabled: false)

        #expect(try await store.listLearningSignals().isEmpty)
        #expect(try await store.listAuditEvents().contains { $0.eventType == "consent.learning_disabled" })
    }

    @Test("a consent push that leaves learning off does not purge again")
    func noPurgeWithoutRevocation() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("butler-consent-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try EncryptedStore(directoryURL: dir, encryptionKey: SymmetricKey(size: .bits256))
        let viewModel = ButlerConsoleViewModel(
            controller: Controller(clock: SystemClock()),
            store: store,
            keychain: KeychainService(service: "com.metacogna.butler.tests.\(UUID().uuidString)"),
            notesConnector: LocalMarkdownNotesConnector(),
            projectsDB: LocalProjectsDatabaseConnector(store: store)
        )
        await viewModel.syncConsentFromBridge(enabled: false, learningEnabled: false)
        #expect(try await store.listAuditEvents().isEmpty)
    }
}
