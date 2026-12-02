import ButlerCore
@testable import ButlerMacHostKit
import CryptoKit
import Foundation
import Testing

/// Active Reflection saves stay in Butler.app's encrypted store (ADR-0006, ADR-0011): versioned,
/// audited, and never executed.
@Suite("Active Reflection host persistence")
struct ActiveReflectionHostTests {
    @MainActor
    private func makeViewModel() throws -> (ButlerConsoleViewModel, EncryptedStore, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("butler-reflection-\(UUID().uuidString)")
        let store = try EncryptedStore(directoryURL: directory, encryptionKey: SymmetricKey(size: .bits256))
        let viewModel = ButlerConsoleViewModel(
            controller: Controller(clock: SystemClock()),
            store: store,
            keychain: KeychainService(service: "com.metacogna.butler.reflection.\(UUID().uuidString)"),
            notesConnector: LocalMarkdownNotesConnector(),
            projectsDB: LocalProjectsDatabaseConnector(store: store)
        )
        return (viewModel, store, directory)
    }

    @Test("validated saves are local, versioned, audited, and never executed")
    @MainActor
    func savesAndVersions() async throws {
        let (viewModel, store, directory) = try makeViewModel()
        defer { try? FileManager.default.removeItem(at: directory) }
        viewModel.reflection = ActiveReflectionDraft(name: "Precise summary", steps: [
            ActiveReflectionStepDraft(id: "read", tool: "notes.read_note", purpose: "Read one note")
        ])
        viewModel.previewActiveReflection()
        #expect(viewModel.reflectionPreview?.version == 1)
        await viewModel.saveActiveReflection()
        #expect(try await store.listRuns().isEmpty, "saving must not execute anything")

        let saved = try #require(viewModel.savedWorkflows.first)
        #expect(try await store.listWorkflowVersions(workflowID: saved.workflowID).count == 1)
        #expect(try await store.listAuditEvents().contains { $0.eventType == "active_reflection.workflow_saved" })

        viewModel.editReflectionWorkflow(saved)
        #expect(viewModel.studioSectionRequest == .reflection)
        viewModel.reflection.name = "Precise summary v2"
        await viewModel.saveActiveReflection()
        #expect(viewModel.reflectionPreview?.version == 2)
        #expect(try await store.listWorkflowVersions(workflowID: saved.workflowID).count == 2)
        #expect(try await store.listRuns().isEmpty)
    }

    @Test("an invalid draft is explained and not saved")
    @MainActor
    func invalidDraftIsNotSaved() async throws {
        let (viewModel, _, directory) = try makeViewModel()
        defer { try? FileManager.default.removeItem(at: directory) }
        viewModel.reflection = ActiveReflectionDraft(name: "", steps: [])
        await viewModel.saveActiveReflection()
        #expect(viewModel.savedWorkflows.isEmpty)
        #expect(viewModel.statusBanner == ActiveReflectionError.invalidName.errorDescription)
    }

    @Test("opening for a Chrome recording imports it; an unknown recording starts fresh")
    @MainActor
    func openImportsRecording() async throws {
        let (viewModel, store, directory) = try makeViewModel()
        defer { try? FileManager.default.removeItem(at: directory) }
        let recording = WorkflowDraft(
            draftId: "draft_1",
            name: "Triage issue",
            createdAtMs: 1_764_633_600_000,
            steps: [BrowserStep(stepId: "step_1", at: 1_764_633_600_000, kind: .visit, site: "Linear", path: "/team/issue")]
        )
        try await store.saveWorkflowDraft(recording)

        await viewModel.openActiveReflection(draftID: "draft_1")
        #expect(viewModel.studioSectionRequest == .reflection)
        #expect(viewModel.reflection.name == "Triage issue")
        #expect(viewModel.reflection.steps.count == 1)

        await viewModel.openActiveReflection(draftID: "missing")
        #expect(viewModel.reflection == ActiveReflectionDraft(), "an unknown recording starts a fresh draft")
    }
}
