import ButlerCore
import Foundation
import Testing

@Suite("Active Reflection workflow builder")
struct ActiveReflectionTests {
    private let registry = ToolRegistry()

    @Test("builds an allow-listed DAG with registry-owned safety metadata")
    func buildsWorkflow() throws {
        let draft = ActiveReflectionDraft(name: "Summarize a note", steps: [
            ActiveReflectionStepDraft(id: "read", tool: "notes.read_note", purpose: "Read the note", outputs: "note_text"),
            ActiveReflectionStepDraft(id: "summarize", tool: "llm.summarize", purpose: "Summarize it", dependencies: "read", inputs: "note_text")
        ])
        let workflow = try ActiveReflectionBuilder.workflow(from: draft, workflowID: "wf_1", version: 2, registry: registry)
        #expect(workflow.steps.map(\.stepID) == ["read", "summarize"])
        #expect(workflow.requiredPermissions == ["llm.invoke", "notes.read"])
        #expect(workflow.steps.allSatisfy { !$0.approvalRequired })
        #expect(workflow.version == 2)
        #expect(workflow.confidence == 1)
    }

    @Test("rejects cycles and missing tools")
    func rejectsInvalidDAG() {
        let cycle = ActiveReflectionDraft(name: "Cycle", steps: [
            ActiveReflectionStepDraft(id: "a", tool: "llm.summarize", purpose: "A", dependencies: "b"),
            ActiveReflectionStepDraft(id: "b", tool: "llm.critique_draft", purpose: "B", dependencies: "a")
        ])
        #expect(throws: WorkflowPlanner.PlanError.cycleDetected) {
            _ = try ActiveReflectionBuilder.workflow(from: cycle, workflowID: "wf_cycle", version: 1, registry: registry)
        }
        let unknown = ActiveReflectionDraft(name: "Unknown", steps: [
            ActiveReflectionStepDraft(id: "a", tool: "browser.click", purpose: "Not allowed")
        ])
        #expect(throws: ActiveReflectionError.missingTool("a")) {
            _ = try ActiveReflectionBuilder.workflow(from: unknown, workflowID: "wf_unknown", version: 1, registry: registry)
        }
    }

    @Test("imported browser actions never become executable implicitly")
    func importRequiresExplicitMapping() throws {
        let recording = WorkflowDraft(
            draftId: "draft_1",
            name: "Recorded task",
            createdAtMs: 1,
            steps: [BrowserStep(stepId: "browser_1", at: 1, kind: .click, site: "Linear", path: "/project", target: "Save")]
        )
        let imported = ActiveReflectionDraft.importing(recording)
        #expect(throws: ActiveReflectionError.unmappedImportedStep("step_1")) {
            _ = try ActiveReflectionBuilder.workflow(from: imported, workflowID: "wf_import", version: 1, registry: registry)
        }

        var mapped = imported
        mapped.steps[0].tool = "llm.summarize"
        mapped.steps[0].purpose = "Explicitly summarize imported context"
        let workflow = try ActiveReflectionBuilder.workflow(from: mapped, workflowID: "wf_import", version: 1, registry: registry)
        #expect(workflow.steps.map(\.tool) == ["llm.summarize"])
    }

    @Test("reference-only recordings still need a separate executable step")
    func referenceOnlyDoesNotCountAsPlan() {
        var draft = ActiveReflectionDraft(name: "Reference")
        draft.steps[0].referenceOnly = true
        #expect(throws: ActiveReflectionError.noExecutableSteps) {
            _ = try ActiveReflectionBuilder.workflow(from: draft, workflowID: "wf_reference", version: 1, registry: registry)
        }
    }
}
