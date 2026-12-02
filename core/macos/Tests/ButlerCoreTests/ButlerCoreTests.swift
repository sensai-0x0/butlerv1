import ButlerCore
import Foundation
import Testing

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
    var approvals: [ApprovalRecord] = []
    var connectorConfigs: [String: ConnectorConfig] = [:]
    var transitions: [ObservedTransition] = []
    var workflowVersions: [WorkflowVersionRecord] = []
    var telemetry: [TelemetryEvent] = []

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
    func listToolCalls(runID: String?) async throws -> [ToolCall] {
        guard let runID else { return toolCalls }
        return toolCalls.filter { $0.runID == runID }
    }
    func saveApproval(_ approval: ApprovalRecord) async throws {
        approvals = approvals.filter { $0.approvalID != approval.approvalID } + [approval]
    }
    func listApprovals(taskID: String?) async throws -> [ApprovalRecord] {
        guard let taskID else { return approvals }
        return approvals.filter { $0.taskID == taskID }
    }
    func saveConnectorConfig(_ config: ConnectorConfig) async throws { connectorConfigs[config.connectorID] = config }
    func loadConnectorConfig(connectorID: String) async throws -> ConnectorConfig? { connectorConfigs[connectorID] }
    func listConnectorConfigs() async throws -> [ConnectorConfig] { Array(connectorConfigs.values) }
    func appendObservedTransition(_ transition: ObservedTransition) async throws { transitions.append(transition) }
    func listObservedTransitions() async throws -> [ObservedTransition] { transitions }
    func saveWorkflowVersion(_ record: WorkflowVersionRecord) async throws { workflowVersions.append(record) }
    func listWorkflowVersions(workflowID: String) async throws -> [WorkflowVersionRecord] {
        workflowVersions.filter { $0.workflowID == workflowID }
    }
    func listAuditEvents(limit: Int, offset: Int) async throws -> [AuditEvent] {
        Array(audits.dropFirst(offset).prefix(limit))
    }
    func appendTelemetryEvent(_ event: TelemetryEvent) async throws { telemetry.append(event) }
    func listTelemetryEvents(category: String?, limit: Int) async throws -> [TelemetryEvent] {
        let matching = category.map { cat in telemetry.filter { $0.category == cat } } ?? telemetry
        return Array(matching.suffix(limit))
    }
    func scrubTaskSensitiveToolArgs(runID: String) async throws {}
    func purgeAllInferredHistory() async throws {
        signals.removeAll()
        transitions.removeAll()
        workflows = workflows.filter { $0.value.createdFrom != .inferred }
    }
    func purgeAllLocalHistory() async throws {
        tasks.removeAll(); workflows.removeAll(); runs.removeAll(); toolCalls.removeAll()
        signals.removeAll(); audits.removeAll(); approvals.removeAll(); transitions.removeAll()
        workflowVersions.removeAll(); telemetry.removeAll()
    }
}

@Suite("ButlerCore Engine & Safety Tests")
struct ButlerCoreTests {
    @Test("Escape preserves candidate while Dismiss suppresses (contextKey, version)")
    func controllerEscapePreservesCandidateWhileDismissSuppressesVersion() async {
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
        #expect(candidate != nil)
        #expect(await controller.state == .available)

        _ = await controller.openPreview()
        _ = await controller.handlePreviewChoice(.cancel)
        #expect(await controller.state == .available)
        #expect(await controller.activeCandidate?.id == "cand_1")

        _ = await controller.handlePreviewChoice(.dismiss)
        #expect(await controller.state == .idle)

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
        #expect(suppressedAttempt == nil)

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
        #expect(nextAttempt?.id == "cand_3")
    }

    @Test("Controller enforces 750ms deadline, 2m expiry, and butlerInitiated anti-self-training guard")
    func controllerEnforcesEvaluationDeadlineExpiryAndButlerInitiatedGuard() async {
        let clock = FakeClock()
        let controller = Controller(clock: clock)
        let snap = SourceSnapshot(rootKey: "notes", contextKey: "doc", version: 1, generation: 1, capturedAtMs: clock.nowMs())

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
        #expect(overBudget == nil)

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
        #expect(valid != nil)

        let ignored = await controller.handleContextTransition(snapshot: snap, butlerInitiated: true) { _, _ in
            Issue.record("butlerInitiated transitions must never invoke evaluator")
            return nil
        }
        #expect(ignored?.id == "fast")

        clock.advance(byMs: 125_000)
        #expect(await controller.expireIfNeeded() == true)
        #expect(await controller.state == .idle)
    }

    @Test("ToolRegistry 6-step gate blocks forbidden and unapproved writes")
    func toolRegistrySixStepGateBlocksForbiddenAndUnapprovedWrites() async throws {
        let clock = FakeClock()
        let store = InMemoryStore()
        let registry = ToolRegistry()

        let forbiddenStep = PlanStep(
            stepID: "s_bad",
            tool: "email.send_message",
            purpose: "Forbidden",
            riskLevel: .highRiskWrite,
            approvalRequired: true
        )
        await #expect(throws: ToolRegistry.GateError.forbiddenTool("email.send_message")) {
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
        }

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

        await #expect(
            throws: ToolRegistry.GateError.approvalRequired(
                stepID: "step_5_write_project",
                tool: "database.update_page_properties",
                risk: .highRiskWrite
            )
        ) {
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
        }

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
        #expect(approved.canExecuteImmediately)
        #expect(approved.intendedCall.idempotencyKey == "task_1:proj_q3_onboarding:database.update_page_properties")
        #expect(await store.toolCalls.count == 2)
    }

    @Test("WorkflowPlanner requires describe_schema before write and 100% source traceability")
    func workflowPlannerRequiresSchemaInspectionAndSourceTraceability() throws {
        let registry = ToolRegistry()
        let canonicalPlan = WorkflowPlanner.makeMeetingNoteToProjectUpdatePlan(sourceRef: "Client-call-Dec-1.md")
        let ordered = try WorkflowPlanner.validateDAG(canonicalPlan, registry: registry)
        #expect(ordered.count == 5)

        let withoutSchema = canonicalPlan.filter { $0.tool != "database.describe_schema" }.map { step -> PlanStep in
            var copy = step
            copy.dependsOn = copy.dependsOn.filter { $0 != "step_3_describe_schema" }
            return copy
        }
        #expect(throws: WorkflowPlanner.PlanError.schemaInspectionMissingBeforeWrite) {
            try WorkflowPlanner.validateDAG(withoutSchema, registry: registry)
        }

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
        #expect(result.proposedRecord.project == "Q3 customer onboarding")
        #expect(result.proposedRecord.status == "In progress")
        #expect(result.proposedRecord.owner == "Ana")
        #expect(result.diffs.count == 8)
    }
}
