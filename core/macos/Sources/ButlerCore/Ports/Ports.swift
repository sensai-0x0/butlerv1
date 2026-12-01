import Foundation

/// Deterministic time abstraction so `ButlerCore` tests control 750ms eval caps
/// and 2-minute candidate expirations without real wall-clock sleeps.
public protocol ClockPort: Sendable {
    func nowMs() -> Int64
    func iso8601Now() -> String
}

public struct SystemClock: ClockPort {
    public init() {}

    public func nowMs() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1000.0)
    }

    public func iso8601Now() -> String {
        ISO8601DateFormatter().string(from: Date())
    }
}

/// Abstract filesystem port injected into `ButlerCore` and `SafeValidator` tests.
public protocol FileSystemPort: Sendable {
    func fileExists(at path: String) -> Bool
    func isRegularFile(at path: String) -> Bool
    func canonicalRealPath(of path: String) throws -> String
    func readText(at path: String) throws -> String
    func writeText(_ text: String, to path: String) throws
}

/// Persistence port for encrypted task envelopes, workflows, runs, tool calls, approvals, configs, and signals.
public protocol StorePort: Sendable {
    func saveTask(_ task: TaskEnvelope) async throws
    func loadTask(id: String) async throws -> TaskEnvelope?
    func listTasks() async throws -> [TaskEnvelope]

    func saveWorkflow(_ workflow: Workflow) async throws
    func listWorkflows() async throws -> [Workflow]
    func deleteWorkflow(id: String) async throws

    func saveRun(_ run: WorkflowRun) async throws
    func listRuns() async throws -> [WorkflowRun]

    func appendToolCall(_ call: ToolCall) async throws
    func findToolCall(idempotencyKey: String) async throws -> ToolCall?
    func listToolCalls(runID: String?) async throws -> [ToolCall]

    func saveApproval(_ approval: ApprovalRecord) async throws
    func listApprovals(taskID: String?) async throws -> [ApprovalRecord]

    func saveConnectorConfig(_ config: ConnectorConfig) async throws
    func loadConnectorConfig(connectorID: String) async throws -> ConnectorConfig?
    func listConnectorConfigs() async throws -> [ConnectorConfig]

    func appendObservedTransition(_ transition: ObservedTransition) async throws
    func listObservedTransitions() async throws -> [ObservedTransition]

    func saveWorkflowVersion(_ record: WorkflowVersionRecord) async throws
    func listWorkflowVersions(workflowID: String) async throws -> [WorkflowVersionRecord]

    func appendLearningSignal(_ signal: LearningSignal) async throws
    func listLearningSignals() async throws -> [LearningSignal]

    func appendAuditEvent(_ event: AuditEvent) async throws
    func listAuditEvents() async throws -> [AuditEvent]
    func listAuditEvents(limit: Int, offset: Int) async throws -> [AuditEvent]

    func appendTelemetryEvent(_ event: TelemetryEvent) async throws
    func listTelemetryEvents(category: String?, limit: Int) async throws -> [TelemetryEvent]

    func scrubTaskSensitiveToolArgs(runID: String) async throws
    func purgeAllInferredHistory() async throws
    func purgeAllLocalHistory() async throws
}

/// Non-synced consent marker port (`kSecAttrSynchronizable = false` on macOS Keychain).
/// Missing marker must fail closed (`learningEnabled == false`).
public protocol ConsentStorePort: Sendable {
    func currentConsentGeneration() async -> Int
    func isLearningEnabled() async -> Bool
    func setLearningEnabled(_ enabled: Bool) async throws -> Int
    func incrementConsentGenerationAndPurge() async throws -> Int
}

/// Proposal-only LLM client port. Outputs are always validated before entering plans.
public protocol LLMClientPort: Sendable {
    func extractStructuredFacts(noteText: String, sourceID: String) async throws -> StructuredMeetingExtraction
    func summarize(text: String) async throws -> String
    func draftProjectUpdate(extraction: StructuredMeetingExtraction, templateHint: String?) async throws -> String
    func critiqueDraft(draft: String, extraction: StructuredMeetingExtraction) async throws -> [String]
}

/// Typed Notion-style database port enforcing `describe_schema` before mapping or writes.
public protocol DatabasePort: Sendable {
    func describeSchema() async throws -> ProjectsDatabaseSchema
    func queryRecords(matchingProject name: String?) async throws -> [ProjectsRecord]
    func readPage(recordID: String) async throws -> ProjectsRecord?
    func createPage(_ record: ProjectsRecord, idempotencyKey: String) async throws -> ProjectsRecord
    func updatePageProperties(recordID: String, record: ProjectsRecord, idempotencyKey: String) async throws -> (updated: ProjectsRecord, rollbackSnapshot: ProjectsRecord)
    func appendPageContent(recordID: String, content: String, idempotencyKey: String) async throws -> (updated: ProjectsRecord, rollbackSnapshot: ProjectsRecord)
}

/// Isolated action execution port revalidating `generation` and target safety before/after awaits.
public protocol ActionRunnerPort: Sendable {
    func execute(candidate: Candidate, currentGeneration: @Sendable () async -> Int) async -> OpenResult
}
