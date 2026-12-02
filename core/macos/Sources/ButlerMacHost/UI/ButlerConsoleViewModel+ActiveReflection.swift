import ButlerCore
import Foundation

/// Active Reflection: turn a recording (or a blank draft) into a validated, versioned workflow.
/// Saving never executes a step, and the result stays in Butler.app's encrypted store.
extension ButlerConsoleViewModel {
    public func openActiveReflection(draftID: String? = nil) async {
        studioSectionRequest = .reflection
        reflectionPreview = nil
        availableChromeDrafts = (try? await store.listWorkflowDrafts()) ?? []
        guard let draftID else {
            reflection = ActiveReflectionDraft()
            return
        }
        if let recording = availableChromeDrafts.first(where: { $0.draftId == draftID }) {
            reflection = ActiveReflectionDraft.importing(recording)
            statusBanner = "Imported recording — map each step explicitly"
        } else {
            reflection = ActiveReflectionDraft()
            statusBanner = "Recording unavailable — started a new Active Reflection"
        }
    }

    public func importChromeDraft(_ recording: WorkflowDraft) {
        reflection = ActiveReflectionDraft.importing(recording)
        reflectionPreview = nil
        statusBanner = "Imported recording — no browser action is executable yet"
    }

    public func editReflectionWorkflow(_ workflow: Workflow) {
        reflection = ActiveReflectionBuilder.draft(from: workflow)
        reflectionPreview = nil
        studioSectionRequest = .reflection
    }

    public func addReflectionStep() {
        let next = (reflection.steps.compactMap { Int($0.id.split(separator: "_").last ?? "") }.max() ?? 0) + 1
        reflection.steps.append(ActiveReflectionStepDraft(id: "step_\(next)"))
        reflectionPreview = nil
    }

    public func previewActiveReflection() {
        do {
            reflectionPreview = try makeReflectionWorkflow()
            statusBanner = "Active Reflection validated — review, then save a new version"
        } catch {
            reflectionPreview = nil
            statusBanner = Self.describe(error)
        }
    }

    public func saveActiveReflection() async {
        do {
            let workflow = try makeReflectionWorkflow()
            try await store.saveWorkflow(workflow)
            try await store.saveWorkflowVersion(WorkflowVersionRecord(
                versionID: "wfv_\(UUID().uuidString)",
                workflowID: workflow.workflowID,
                version: workflow.version,
                workflow: workflow,
                reason: "Explicit Active Reflection save",
                createdAt: clock.iso8601Now()
            ))
            try await store.appendAuditEvent(AuditEvent(
                eventID: UUID().uuidString,
                timestamp: clock.iso8601Now(),
                eventType: "active_reflection.workflow_saved",
                actor: "user",
                summary: "Saved '\(workflow.name)' v\(workflow.version) without executing it"
            ))
            reflection.workflowID = workflow.workflowID
            reflectionPreview = workflow
            await bridgeServer?.broadcastWorkflowSaved(workflow)
            statusBanner = "Saved '\(workflow.name)' v\(workflow.version) locally — no steps executed"
            await refreshPersistedViews()
        } catch {
            statusBanner = Self.describe(error)
        }
    }

    private func makeReflectionWorkflow() throws -> Workflow {
        let workflowID = reflection.workflowID ?? "wf_\(UUID().uuidString)"
        let priorVersion = savedWorkflows.first(where: { $0.workflowID == workflowID })?.version ?? 0
        return try ActiveReflectionBuilder.workflow(
            from: reflection,
            workflowID: workflowID,
            version: priorVersion + 1,
            registry: registry
        )
    }

    private static func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? String(describing: error)
    }
}
