import ButlerCore
import Foundation
import XCTest

final class FakeClock: ClockPort, @unchecked Sendable {
    private let lock = NSLock()
    private var currentMs: Int64

    init(startMs: Int64 = 1_700_000_000_000) {
        self.currentMs = startMs
    }

    func advance(byMs delta: Int64) {
        lock.lock()
        defer { lock.unlock() }
        currentMs += delta
    }

    func nowMs() -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        return currentMs
    }

    func iso8601Now() -> String {
        "2026-12-01T12:00:00Z"
    }
}

actor InMemoryStore: StorePort {
    var tasks: [String: TaskEnvelope] = [:]
    var workflows: [String: Workflow] = [:]
    var runs: [String: WorkflowRun] = [:]
    var toolCalls: [ToolCall] = []
    var signals: [LearningSignal] = []
    var audits: [AuditEvent] = []

    func saveTask(_ task: TaskEnvelope) async throws { tasks[task.taskID] = task }
    func loadTask(id: String) async throws -> TaskEnvelope? { tasks[id] }
    func listTasks() async throws -> [TaskEnvelope] { Array(tasks.values) }
    func saveWorkflow(_ workflow: Workflow) async throws { workflows[workflow.workflowID] = workflow }
    func listWorkflows() async throws -> [Workflow] { Array(workflows.values) }
    func deleteWorkflow(id: String) async throws { workflows.removeValue(forKey: id) }
    func saveRun(_ run: WorkflowRun) async throws { runs[run.runID] = run }
    func listRuns() async throws -> [WorkflowRun] { Array(runs.values) }
    func appendToolCall(_ call: ToolCall) async throws { toolCalls.append(call) }
    func findToolCall(idempotencyKey: String) async throws -> ToolCall? {
        toolCalls.last { $0.idempotencyKey == idempotencyKey && $0.result != nil }
    }
    func appendLearningSignal(_ signal: LearningSignal) async throws { signals.append(signal) }
    func listLearningSignals() async throws -> [LearningSignal] { signals }
    func appendAuditEvent(_ event: AuditEvent) async throws { audits.append(event) }
    func listAuditEvents() async throws -> [AuditEvent] { audits }
    func purgeAllInferredHistory() async throws {
        signals.removeAll()
        workflows = workflows.filter { $0.value.createdFrom != .inferred }
    }
}

final class ButlerCoreTests: XCTestCase {
    func testControllerEscapePreservesCandidateWhileDismissSuppressesVersion() async {
        let clock = FakeClock()
        let controller = Controller(clock: clock)
        let snap1 = SourceSnapshot(rootKey: "notes", contextKey: "client-call", version: 1, generation: 1, capturedAtMs: clock.nowMs())

        let candidate = await controller.handleContextTransition(snapshot: snap1) { src, expiresAt in
            Candidate(
                id: "cand_1",
                source: src,
                targetRef: "workflow://meeting-note",
                targetSummary: "Meeting note -> Project update",
                targetKind: .workflow,
                evidence: CandidateEvidence(kind: "meeting_note", reason: "Matches project update template"),
                expiresAtMs: expiresAt,
                action: .openWorkflowConsole
            )
        }
        XCTAssertNotNil(candidate)
        let stateAfterEval = await controller.state
        XCTAssertEqual(stateAfterEval, .available)

        // Open preview then Escape (cancel): candidate must stay available
        _ = await controller.openPreview()
        _ = await controller.handlePreviewChoice(.cancel)
        let stateAfterEsc = await controller.state
        let preserved = await controller.activeCandidate
        XCTAssertEqual(stateAfterEsc, .available)
        XCTAssertEqual(preserved?.id, "cand_1")

        // Dismiss: suppresses version 1
        _ = await controller.handlePreviewChoice(.dismiss)
        let stateAfterDismiss = await controller.state
        XCTAssertEqual(stateAfterDismiss, .idle)

        let suppressedAttempt = await controller.handleContextTransition(snapshot: snap1) { src, expiresAt in
            Candidate(
                id: "cand_2",
                source: src,
                targetRef: "workflow://meeting-note",
                targetSummary: "Meeting note -> Project update",
                targetKind: .workflow,
                evidence: CandidateEvidence(kind: "meeting_note", reason: "Matches"),
                expiresAtMs: expiresAt,
                action: .openWorkflowConsole
            )
        }
        XCTAssertNil(suppressedAttempt)

        // Incrementing version allows evaluation again
        let snap2 = SourceSnapshot(rootKey: "notes", contextKey: "client-call", version: 2, generation: 2, capturedAtMs: clock.nowMs())
        let nextAttempt = await controller.handleContextTransition(snapshot: snap2) { src, expiresAt in
            Candidate(
                id: "cand_3",
                source: src,
                targetRef: "workflow://meeting-note",
                targetSummary: "Meeting note -> Project update",
                targetKind: .workflow,
                evidence: CandidateEvidence(kind: "meeting_note", reason: "Matches"),
                expiresAtMs: expiresAt,
                action: .openWorkflowConsole
            )
        }
        XCTAssertEqual(nextAttempt?.id, "cand_3")
    }

    func testControllerEnforcesEvaluationDeadlineExpiryAndButlerInitiatedGuard() async {
        let clock = FakeClock()
        let controller = Controller(clock: clock)
        let snap = SourceSnapshot(rootKey: "notes", contextKey: "doc", version: 1, generation: 1, capturedAtMs: clock.nowMs())

        // Exceeding 750ms deadline drops candidate silently
        let overBudget = await controller.handleContextTransition(snapshot: snap) { src, expiresAt in
            clock.advance(byMs: 800)
            return Candidate(
                id: "slow",
                source: src,
                targetRef: "workflow://slow",
                targetSummary: "Slow",
                targetKind: .workflow,
                evidence: CandidateEvidence(kind: "test", reason: "Slow"),
                expiresAtMs: expiresAt,
                action: .openWorkflowConsole
            )
        }
        XCTAssertNil(overBudget)

        // Valid evaluation followed by 2-minute expiry
        let valid = await controller.handleContextTransition(snapshot: snap) { src, expiresAt in
            Candidate(
                id: "fast",
                source: src,
                targetRef: "workflow://fast",
                targetSummary: "Fast",
                targetKind: .workflow,
                evidence: CandidateEvidence(kind: "test", reason: "Fast"),
                expiresAtMs: expiresAt,
                action: .openWorkflowConsole
            )
        }
        XCTAssertNotNil(valid)

        // butlerInitiated = true must not overwrite active candidate or trigger re-eval
        let ignored = await controller.handleContextTransition(snapshot: snap, butlerInitiated: true) { _, _ in
            XCTFail("butlerInitiated transitions must never invoke evaluator")
            return nil
        }
        XCTAssertEqual(ignored?.id, "fast")

        clock.advance(byMs: 125_000)
        let expired = await controller.expireIfNeeded()
        XCTAssertTrue(expired)
        let stateAfterExpiry = await controller.state
        XCTAssertEqual(stateAfterExpiry, .idle)
    }

    func testToolRegistrySixStepGateBlocksForbiddenAndUnapprovedWrites() async throws {
        let clock = FakeClock()
        let store = InMemoryStore()
        let registry = ToolRegistry()

        // 1. Forbidden tool rejected
        let forbiddenStep = PlanStep(
            stepID: "s_bad",
            tool: "email.send_message",
            purpose: "Forbidden",
            riskLevel: .highRiskWrite,
            approvalRequired: true
        )
        do {
            _ = try await registry.evaluatePreCallGate(
                step: forbiddenStep,
                runID: "run_1",
                taskID: "task_1",
                targetRecord: "proj",
                arguments: [:],
                completedStepIDs: [],
                satisfiedPreconditions: [],
                approvalStatus: .approved,
                clock: clock,
                store: store
            )
            XCTFail("Expected forbiddenTool error")
        } catch let err as ToolRegistry.GateError {
            XCTAssertEqual(err, .forbiddenTool("email.send_message"))
        }

        // 2. High-risk DB write blocked without approval
        let writeStep = PlanStep(
            stepID: "step_5_write_project",
            tool: "database.update_page_properties",
            purpose: "Update Projects",
            dependsOn: ["step_4_draft_and_map"],
            preconditions: ["schema_inspected"],
            riskLevel: .highRiskWrite,
            approvalRequired: true
        )
        let args: [String: JSONValue] = [
            "record_id": .string("proj_q3_onboarding"),
            "Project": .string("Q3 customer onboarding"),
            "Status": .string("In progress"),
            "Source note": .string("fixture://Client-call-Dec-1.md"),
            "Last updated": .string("2026-12-01T12:00:00Z")
        ]

        do {
            _ = try await registry.evaluatePreCallGate(
                step: writeStep,
                runID: "run_1",
                taskID: "task_1",
                targetRecord: "proj_q3_onboarding",
                arguments: args,
                completedStepIDs: ["step_4_draft_and_map"],
                satisfiedPreconditions: ["schema_inspected"],
                approvalStatus: .pending,
                clock: clock,
                store: store
            )
            XCTFail("Expected approvalRequired")
        } catch let err as ToolRegistry.GateError {
            XCTAssertEqual(err, .approvalRequired(stepID: "step_5_write_project", tool: "database.update_page_properties", risk: .highRiskWrite))
        }

        // 3. Approved write passes gate and logs ToolCall
        let approved = try await registry.evaluatePreCallGate(
            step: writeStep,
            runID: "run_1",
            taskID: "task_1",
            targetRecord: "proj_q3_onboarding",
            arguments: args,
            completedStepIDs: ["step_4_draft_and_map"],
            satisfiedPreconditions: ["schema_inspected"],
            approvalStatus: .approved,
            clock: clock,
            store: store
        )
        XCTAssertTrue(approved.canExecuteImmediately)
        XCTAssertEqual(approved.intendedCall.idempotencyKey, "task_1:proj_q3_onboarding:database.update_page_properties")
        let loggedCalls = await store.toolCalls
        XCTAssertEqual(loggedCalls.count, 2)
    }

    func testWorkflowPlannerRequiresSchemaInspectionAndSourceTraceability() throws {
        let registry = ToolRegistry()
        let canonicalPlan = WorkflowPlanner.makeMeetingNoteToProjectUpdatePlan(sourceRef: "Client-call-Dec-1.md")
        let ordered = try WorkflowPlanner.validateDAG(canonicalPlan, registry: registry)
        XCTAssertEqual(ordered.count, 5)

        // Removing describe_schema before write must fail
        let withoutSchema = canonicalPlan.filter { $0.tool != "database.describe_schema" }.map { step -> PlanStep in
            var copy = step
            copy.dependsOn = copy.dependsOn.filter { $0 != "step_3_describe_schema" }
            return copy
        }
        XCTAssertThrowsError(try WorkflowPlanner.validateDAG(withoutSchema, registry: registry))

        // Build field diff for canonical Q3 customer onboarding fixture
        let extraction = StructuredMeetingExtraction(
            projectName: "Q3 customer onboarding",
            status: "In progress",
            owner: "Ana",
            dueDate: "2026-12-15",
            decisions: [ExtractedFact(category: "decision", value: "Use phased rollout", sourceSpan: SourceSpan(sourceID: "dec1", lineNumber: 3, quotedText: "We agreed to use a phased rollout for onboarding."))],
            risks: [ExtractedFact(category: "risk", value: "Vendor API access pending", sourceSpan: SourceSpan(sourceID: "dec1", lineNumber: 5, quotedText: "The vendor API access is still pending."))],
            actionItems: [ExtractedFact(category: "action_item", value: "Prepare phased rollout plan", sourceSpan: SourceSpan(sourceID: "dec1", lineNumber: 4, quotedText: "Ana owns the rollout plan."))]
        )
        let result = try WorkflowPlanner.buildFieldDiff(
            extraction: extraction,
            sourceNoteRef: "fixture://Client-call-Dec-1.md",
            existingRecord: nil,
            liveSchema: ProjectsDatabaseSchema.canonical,
            timestampISO: "2026-12-01T12:00:00Z"
        )
        XCTAssertEqual(result.proposedRecord.project, "Q3 customer onboarding")
        XCTAssertEqual(result.proposedRecord.status, "In progress")
        XCTAssertEqual(result.proposedRecord.owner, "Ana")
        XCTAssertEqual(result.diffs.count, 8)
    }
}
