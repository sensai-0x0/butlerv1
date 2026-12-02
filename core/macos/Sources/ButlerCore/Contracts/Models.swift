import Foundation

// MARK: - Risk & Status Enums

public enum RiskLevel: String, Sendable, Codable, Equatable, CaseIterable {
    case read
    case lowRiskWrite = "low_risk_write"
    case highRiskWrite = "high_risk_write"
}

public enum TaskStatus: String, Sendable, Codable, Equatable {
    case draft
    case awaitingApproval = "awaiting_approval"
    case running
    case blocked
    case completed
    case failed
    case cancelled
}

public enum PlanStepStatus: String, Sendable, Codable, Equatable {
    case pending
    case ready
    case running
    case awaitingApproval = "awaiting_approval"
    case completed
    case failed
    case skipped
}

public enum FailurePolicy: String, Sendable, Codable, Equatable {
    case retry
    case askUser = "ask_user"
    case skip
    case abort
}

public enum ArgumentValidationStatus: String, Sendable, Codable, Equatable {
    case passed
    case failed
}

public enum ApprovalStatus: String, Sendable, Codable, Equatable {
    case notRequired = "not_required"
    case pending
    case approved
    case rejected
    case expired
}

public enum CorrectionType: String, Sendable, Codable, Equatable {
    case accept
    case edit
    case reject
    case reorder
    case removeStep = "remove_step"
    case addStep = "add_step"
}

public enum WorkflowOriginSource: String, Sendable, Codable, Equatable {
    case userSaved = "user_saved"
    case inferred
}

// MARK: - Core Data Models (Mirrored from shared/schemas/)

public struct TaskOrigin: Sendable, Codable, Equatable {
    public enum Surface: String, Sendable, Codable, Equatable {
        case chrome
        case macos
        case shortcuts
        case api
    }

    public var surface: Surface
    public var app: String
    public var documentID: String?
    public var url: String?
    public var selectionRange: [Int]?

    enum CodingKeys: String, CodingKey {
        case surface
        case app
        case documentID = "document_id"
        case url
        case selectionRange = "selection_range"
    }

    public init(surface: Surface, app: String, documentID: String? = nil, url: String? = nil, selectionRange: [Int]? = nil) {
        self.surface = surface
        self.app = app
        self.documentID = documentID
        self.url = url
        self.selectionRange = selectionRange
    }
}

public struct TaskInput: Sendable, Codable, Equatable {
    public enum InputType: String, Sendable, Codable, Equatable {
        case text
        case file
        case url
        case databaseRecord = "database_record"
        case screenshot
    }

    public var inputID: String
    public var type: InputType
    public var source: String
    public var contentRef: String
    public var permissions: [String]

    enum CodingKeys: String, CodingKey {
        case inputID = "input_id"
        case type
        case source
        case contentRef = "content_ref"
        case permissions
    }

    public init(inputID: String, type: InputType, source: String, contentRef: String, permissions: [String] = []) {
        self.inputID = inputID
        self.type = type
        self.source = source
        self.contentRef = contentRef
        self.permissions = permissions
    }
}

public struct RetryPolicy: Sendable, Codable, Equatable {
    public var maxAttempts: Int
    public var backoffMs: Int

    enum CodingKeys: String, CodingKey {
        case maxAttempts = "max_attempts"
        case backoffMs = "backoff_ms"
    }

    public init(maxAttempts: Int = 0, backoffMs: Int = 0) {
        self.maxAttempts = maxAttempts
        self.backoffMs = backoffMs
    }
}

public struct PlanStep: Sendable, Codable, Equatable, Identifiable {
    public var id: String { stepID }
    public var stepID: String
    public var tool: String
    public var purpose: String
    public var dependsOn: [String]
    public var inputs: [String]
    public var outputs: [String]
    public var preconditions: [String]
    public var riskLevel: RiskLevel
    public var approvalRequired: Bool
    public var retryPolicy: RetryPolicy
    public var onFailure: FailurePolicy
    public var status: PlanStepStatus

    enum CodingKeys: String, CodingKey {
        case stepID = "step_id"
        case tool
        case purpose
        case dependsOn = "depends_on"
        case inputs
        case outputs
        case preconditions
        case riskLevel = "risk_level"
        case approvalRequired = "approval_required"
        case retryPolicy = "retry_policy"
        case onFailure = "on_failure"
        case status
    }

    public init(
        stepID: String,
        tool: String,
        purpose: String,
        dependsOn: [String] = [],
        inputs: [String] = [],
        outputs: [String] = [],
        preconditions: [String] = [],
        riskLevel: RiskLevel,
        approvalRequired: Bool,
        retryPolicy: RetryPolicy = RetryPolicy(),
        onFailure: FailurePolicy = .askUser,
        status: PlanStepStatus = .pending
    ) {
        self.stepID = stepID
        self.tool = tool
        self.purpose = purpose
        self.dependsOn = dependsOn
        self.inputs = inputs
        self.outputs = outputs
        self.preconditions = preconditions
        self.riskLevel = riskLevel
        self.approvalRequired = approvalRequired
        self.retryPolicy = retryPolicy
        self.onFailure = onFailure
        self.status = status
    }
}

public struct ToolMetadata: Sendable, Codable, Equatable {
    public var name: String
    public var connector: String
    public var description: String
    public var inputSchema: [String: JSONValue]
    public var outputSchema: [String: JSONValue]
    public var riskLevel: RiskLevel
    public var requiredPermissions: [String]
    public var approvalPolicy: String
    public var retryPolicy: RetryPolicy
    public var timeout: Int
    public var idempotencyBehavior: String
    public var undoStrategy: String
    public var rateLimit: [String: JSONValue]
    public var authenticationRequirements: [String]
    public var failureStates: [String]

    enum CodingKeys: String, CodingKey {
        case name
        case connector
        case description
        case inputSchema = "input_schema"
        case outputSchema = "output_schema"
        case riskLevel = "risk_level"
        case requiredPermissions = "required_permissions"
        case approvalPolicy = "approval_policy"
        case retryPolicy = "retry_policy"
        case timeout
        case idempotencyBehavior = "idempotency_behavior"
        case undoStrategy = "undo_strategy"
        case rateLimit = "rate_limit"
        case authenticationRequirements = "authentication_requirements"
        case failureStates = "failure_states"
    }

    public init(
        name: String,
        connector: String,
        description: String,
        inputSchema: [String: JSONValue],
        outputSchema: [String: JSONValue],
        riskLevel: RiskLevel,
        requiredPermissions: [String],
        approvalPolicy: String,
        retryPolicy: RetryPolicy,
        timeout: Int,
        idempotencyBehavior: String,
        undoStrategy: String,
        rateLimit: [String: JSONValue],
        authenticationRequirements: [String],
        failureStates: [String]
    ) {
        self.name = name
        self.connector = connector
        self.description = description
        self.inputSchema = inputSchema
        self.outputSchema = outputSchema
        self.riskLevel = riskLevel
        self.requiredPermissions = requiredPermissions
        self.approvalPolicy = approvalPolicy
        self.retryPolicy = retryPolicy
        self.timeout = timeout
        self.idempotencyBehavior = idempotencyBehavior
        self.undoStrategy = undoStrategy
        self.rateLimit = rateLimit
        self.authenticationRequirements = authenticationRequirements
        self.failureStates = failureStates
    }
}

public struct ToolCall: Sendable, Codable, Equatable, Identifiable {
    public var id: String { callID }
    public var callID: String
    public var runID: String
    public var stepID: String
    public var tool: String
    public var connector: String
    public var arguments: [String: JSONValue]
    public var argumentValidation: ArgumentValidationStatus
    public var riskLevel: RiskLevel
    public var requiresApproval: Bool
    public var approvalStatus: ApprovalStatus
    public var idempotencyKey: String
    public var rollbackSnapshot: [String: JSONValue]?
    public var result: [String: JSONValue]?
    public var error: [String: JSONValue]?
    public var startedAt: String
    public var completedAt: String?

    enum CodingKeys: String, CodingKey {
        case callID = "call_id"
        case runID = "run_id"
        case stepID = "step_id"
        case tool
        case connector
        case arguments
        case argumentValidation = "argument_validation"
        case riskLevel = "risk_level"
        case requiresApproval = "requires_approval"
        case approvalStatus = "approval_status"
        case idempotencyKey = "idempotency_key"
        case rollbackSnapshot = "rollback_snapshot"
        case result
        case error
        case startedAt = "started_at"
        case completedAt = "completed_at"
    }

    public init(
        callID: String,
        runID: String,
        stepID: String,
        tool: String,
        connector: String,
        arguments: [String: JSONValue],
        argumentValidation: ArgumentValidationStatus,
        riskLevel: RiskLevel,
        requiresApproval: Bool,
        approvalStatus: ApprovalStatus,
        idempotencyKey: String,
        rollbackSnapshot: [String: JSONValue]? = nil,
        result: [String: JSONValue]? = nil,
        error: [String: JSONValue]? = nil,
        startedAt: String,
        completedAt: String? = nil
    ) {
        self.callID = callID
        self.runID = runID
        self.stepID = stepID
        self.tool = tool
        self.connector = connector
        self.arguments = arguments
        self.argumentValidation = argumentValidation
        self.riskLevel = riskLevel
        self.requiresApproval = requiresApproval
        self.approvalStatus = approvalStatus
        self.idempotencyKey = idempotencyKey
        self.rollbackSnapshot = rollbackSnapshot
        self.result = result
        self.error = error
        self.startedAt = startedAt
        self.completedAt = completedAt
    }
}

public struct ApprovalRecord: Sendable, Codable, Equatable, Identifiable {
    public var id: String { approvalID }
    public var approvalID: String
    public var taskID: String?
    public var runID: String?
    public var stepID: String
    public var status: ApprovalStatus
    public var decidedAt: String?
    public var scopeNote: String?
    public var diffHash: String?

    enum CodingKeys: String, CodingKey {
        case approvalID = "approval_id"
        case taskID = "task_id"
        case runID = "run_id"
        case stepID = "step_id"
        case status
        case decidedAt = "decided_at"
        case scopeNote = "scope_note"
        case diffHash = "diff_hash"
    }

    public init(
        approvalID: String,
        taskID: String? = nil,
        runID: String? = nil,
        stepID: String,
        status: ApprovalStatus,
        decidedAt: String? = nil,
        scopeNote: String? = nil,
        diffHash: String? = nil
    ) {
        self.approvalID = approvalID
        self.taskID = taskID
        self.runID = runID
        self.stepID = stepID
        self.status = status
        self.decidedAt = decidedAt
        self.scopeNote = scopeNote
        self.diffHash = diffHash
    }
}

public struct AuditEvent: Sendable, Codable, Equatable, Identifiable {
    public var id: String { eventID }
    public var eventID: String
    public var timestamp: String
    public var eventType: String
    public var actor: String
    public var summary: String

    enum CodingKeys: String, CodingKey {
        case eventID = "event_id"
        case timestamp
        case eventType = "event_type"
        case actor
        case summary
    }

    public init(eventID: String, timestamp: String, eventType: String, actor: String = "system", summary: String) {
        self.eventID = eventID
        self.timestamp = timestamp
        self.eventType = eventType
        self.actor = actor
        self.summary = summary
    }
}

public struct TaskEnvelope: Sendable, Codable, Equatable, Identifiable {
    public var id: String { taskID }
    public var taskID: String
    public var schemaVersion: String
    public var intent: String
    public var origin: TaskOrigin
    public var inputs: [TaskInput]
    public var context: [String: JSONValue]
    public var workflowID: String?
    public var plan: [PlanStep]
    public var status: TaskStatus
    public var artifacts: [[String: JSONValue]]
    public var toolCalls: [ToolCall]
    public var approvals: [ApprovalRecord]
    public var audit: [AuditEvent]

    enum CodingKeys: String, CodingKey {
        case taskID = "task_id"
        case schemaVersion = "schema_version"
        case intent
        case origin
        case inputs
        case context
        case workflowID = "workflow_id"
        case plan
        case status
        case artifacts
        case toolCalls = "tool_calls"
        case approvals
        case audit
    }

    public init(
        taskID: String,
        schemaVersion: String = "1.0",
        intent: String,
        origin: TaskOrigin,
        inputs: [TaskInput],
        context: [String: JSONValue] = [:],
        workflowID: String? = nil,
        plan: [PlanStep] = [],
        status: TaskStatus = .draft,
        artifacts: [[String: JSONValue]] = [],
        toolCalls: [ToolCall] = [],
        approvals: [ApprovalRecord] = [],
        audit: [AuditEvent] = []
    ) {
        self.taskID = taskID
        self.schemaVersion = schemaVersion
        self.intent = intent
        self.origin = origin
        self.inputs = inputs
        self.context = context
        self.workflowID = workflowID
        self.plan = plan
        self.status = status
        self.artifacts = artifacts
        self.toolCalls = toolCalls
        self.approvals = approvals
        self.audit = audit
    }
}

public struct Workflow: Sendable, Codable, Equatable, Identifiable {
    public var id: String { workflowID }
    public var workflowID: String
    public var name: String
    public var trigger: String
    public var steps: [PlanStep]
    public var inputSchema: [String: JSONValue]
    public var outputSchema: [String: JSONValue]
    public var requiredPermissions: [String]
    public var confidence: Double
    public var usageCount: Int
    public var createdFrom: WorkflowOriginSource
    public var version: Int

    enum CodingKeys: String, CodingKey {
        case workflowID = "workflow_id"
        case name
        case trigger
        case steps
        case inputSchema = "input_schema"
        case outputSchema = "output_schema"
        case requiredPermissions = "required_permissions"
        case confidence
        case usageCount = "usage_count"
        case createdFrom = "created_from"
        case version
    }

    public init(
        workflowID: String,
        name: String,
        trigger: String,
        steps: [PlanStep],
        inputSchema: [String: JSONValue] = [:],
        outputSchema: [String: JSONValue] = [:],
        requiredPermissions: [String] = [],
        confidence: Double,
        usageCount: Int = 0,
        createdFrom: WorkflowOriginSource,
        version: Int = 1
    ) {
        self.workflowID = workflowID
        self.name = name
        self.trigger = trigger
        self.steps = steps
        self.inputSchema = inputSchema
        self.outputSchema = outputSchema
        self.requiredPermissions = requiredPermissions
        self.confidence = confidence
        self.usageCount = usageCount
        self.createdFrom = createdFrom
        self.version = version
    }
}

public struct LearningSignal: Sendable, Codable, Equatable, Identifiable {
    public var id: String { signalID }
    public var signalID: String
    public var runID: String
    public var workflowID: String?
    public var stepID: String
    public var field: String
    public var modelOutput: String
    public var userCorrection: String
    public var correctionType: CorrectionType
    public var lesson: String
    public var createdAt: String?

    enum CodingKeys: String, CodingKey {
        case signalID = "signal_id"
        case runID = "run_id"
        case workflowID = "workflow_id"
        case stepID = "step_id"
        case field
        case modelOutput = "model_output"
        case userCorrection = "user_correction"
        case correctionType = "correction_type"
        case lesson
        case createdAt = "created_at"
    }

    public init(
        signalID: String,
        runID: String,
        workflowID: String? = nil,
        stepID: String,
        field: String,
        modelOutput: String,
        userCorrection: String,
        correctionType: CorrectionType,
        lesson: String,
        createdAt: String? = nil
    ) {
        self.signalID = signalID
        self.runID = runID
        self.workflowID = workflowID
        self.stepID = stepID
        self.field = field
        self.modelOutput = modelOutput
        self.userCorrection = userCorrection
        self.correctionType = correctionType
        self.lesson = lesson
        self.createdAt = createdAt
    }
}

public struct WorkflowRun: Sendable, Codable, Equatable, Identifiable {
    public var id: String { runID }
    public var runID: String
    public var taskID: String
    public var workflowID: String?
    public var startedAt: String
    public var completedAt: String?
    public var status: TaskStatus
    public var plan: [PlanStep]
    public var artifacts: [[String: JSONValue]]
    public var toolCalls: [ToolCall]
    public var userEdits: [LearningSignal]
    public var outcome: [String: JSONValue]

    enum CodingKeys: String, CodingKey {
        case runID = "run_id"
        case taskID = "task_id"
        case workflowID = "workflow_id"
        case startedAt = "started_at"
        case completedAt = "completed_at"
        case status
        case plan
        case artifacts
        case toolCalls = "tool_calls"
        case userEdits = "user_edits"
        case outcome
    }

    public init(
        runID: String,
        taskID: String,
        workflowID: String? = nil,
        startedAt: String,
        completedAt: String? = nil,
        status: TaskStatus,
        plan: [PlanStep],
        artifacts: [[String: JSONValue]] = [],
        toolCalls: [ToolCall] = [],
        userEdits: [LearningSignal] = [],
        outcome: [String: JSONValue] = [:]
    ) {
        self.runID = runID
        self.taskID = taskID
        self.workflowID = workflowID
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.status = status
        self.plan = plan
        self.artifacts = artifacts
        self.toolCalls = toolCalls
        self.userEdits = userEdits
        self.outcome = outcome
    }
}

// MARK: - Bridge & Cue Contracts

public struct SourceSnapshot: Sendable, Codable, Equatable {
    public var rootKey: String
    public var contextKey: String
    public var documentKey: String?
    public var sourcePath: String?
    public var origin: String?
    public var normalizedPath: String?
    public var tabId: Int?
    public var windowId: Int?
    public var domVersion: Int?
    public var isFocused: Bool
    public var version: Int
    public var generation: Int
    public var capturedAtMs: Int64

    public init(
        rootKey: String,
        contextKey: String,
        documentKey: String? = nil,
        sourcePath: String? = nil,
        origin: String? = nil,
        normalizedPath: String? = nil,
        tabId: Int? = nil,
        windowId: Int? = nil,
        domVersion: Int? = nil,
        isFocused: Bool = true,
        version: Int,
        generation: Int,
        capturedAtMs: Int64
    ) {
        self.rootKey = rootKey
        self.contextKey = contextKey
        self.documentKey = documentKey
        self.sourcePath = sourcePath
        self.origin = origin
        self.normalizedPath = normalizedPath
        self.tabId = tabId
        self.windowId = windowId
        self.domVersion = domVersion
        self.isFocused = isFocused
        self.version = version
        self.generation = generation
        self.capturedAtMs = capturedAtMs
    }
}

public struct CandidateEvidence: Sendable, Codable, Equatable {
    public var kind: String
    public var reason: String
    public var layout: String?
    public var support: Int?
    public var sampleSize: Int?

    public init(kind: String, reason: String, layout: String? = nil, support: Int? = nil, sampleSize: Int? = nil) {
        self.kind = kind
        self.reason = reason
        self.layout = layout
        self.support = support
        self.sampleSize = sampleSize
    }
}

public struct Candidate: Sendable, Codable, Equatable, Identifiable {
    public enum TargetKind: String, Sendable, Codable, Equatable {
        case workflow
        case existingFile = "existing_file"
        case browserTab = "browser_tab"
        case databaseRecord = "database_record"
        case note
    }

    public enum AllowedAction: String, Sendable, Codable, Equatable {
        case openExistingFile = "open-existing-file"
        case openWorkflowConsole = "open-workflow-console"
        case focusTab = "focus-tab"
        case openAllowlistedURL = "open-allowlisted-url"
        case stageDraft = "stage-draft"
    }

    public var id: String
    public var source: SourceSnapshot
    public var targetRef: String
    public var targetSummary: String
    public var targetKind: TargetKind
    public var evidence: CandidateEvidence
    public var expiresAtMs: Int64
    public var action: AllowedAction

    public init(
        id: String,
        source: SourceSnapshot,
        targetRef: String,
        targetSummary: String,
        targetKind: TargetKind,
        evidence: CandidateEvidence,
        expiresAtMs: Int64,
        action: AllowedAction
    ) {
        self.id = id
        self.source = source
        self.targetRef = targetRef
        self.targetSummary = targetSummary
        self.targetKind = targetKind
        self.evidence = evidence
        self.expiresAtMs = expiresAtMs
        self.action = action
    }
}

public enum PreviewChoice: String, Sendable, Codable, Equatable {
    case open
    case dismiss
    case cancel
}

public struct OpenResult: Sendable, Codable, Equatable {
    public enum Status: String, Sendable, Codable, Equatable {
        case opened
        case staleContext = "stale-context"
        case missingTarget = "missing-target"
        case rejectedTarget = "rejected-target"
        case openFailed = "open-failed"
    }

    public var candidateId: String
    public var generation: Int
    public var status: Status
    public var butlerInitiated: Bool?
    public var reason: String?

    public init(candidateId: String, generation: Int, status: Status, butlerInitiated: Bool? = nil, reason: String? = nil) {
        self.candidateId = candidateId
        self.generation = generation
        self.status = status
        self.butlerInitiated = butlerInitiated
        self.reason = reason
    }
}

public struct BridgeEnvelope: Sendable, Codable, Equatable {
    public enum SourceClient: String, Sendable, Codable, Equatable, CaseIterable {
        case chrome
        case vscode
        case macos
    }

    public enum MessageType: String, Sendable, Codable, Equatable, CaseIterable {
        case hello
        case helloAck = "hello_ack"
        case contextEvent = "context_event"
        case candidateOffer = "candidate_offer"
        case candidateClear = "candidate_clear"
        case previewDecision = "preview_decision"
        case executeAction = "execute_action"
        case actionResult = "action_result"
        case consentUpdate = "consent_update"
        /// Sent by `butler-bridge-host` itself (not the Mac app) when it can't reach the app.
        case hostStatus = "host_status"
        /// Chrome -> Mac: a saved Building-mode recording (payload: WorkflowDraft.schema.json).
        case workflowDraft = "workflow_draft"
        /// Mac -> Chrome: accepted or rejected (payload: WorkflowDraftAck.schema.json).
        case workflowDraftAck = "workflow_draft_ack"
        /// Chrome -> Mac: revisioned snapshot of runs and mode (payload: ActivitySync.schema.json).
        case activitySync = "activity_sync"
        /// Chrome -> Mac: explicitly open Active Reflection (payload: ActiveReflectionOpen.schema.json).
        case activeReflectionOpen = "active_reflection_open"
        /// Mac -> Chrome: Active Reflection opened, or no window can show it (payload: ActiveReflectionAck.schema.json).
        case activeReflectionAck = "active_reflection_ack"
        /// Mac -> Chrome: a workflow version the user saved; ID, name and version only (payload: WorkflowSaved.schema.json).
        case workflowSaved = "workflow_saved"
    }

    public var protocolVersion: Int
    public var msgId: String
    public var sourceClient: SourceClient
    public var generation: Int
    public var sentAtMs: Int64
    public var type: MessageType
    public var butlerInitiated: Bool?
    public var inReplyTo: String?
    public var typedPayload: BridgePayload

    /// JSON dictionary representation preserved for boundary inspection and compatibility assertions.
    public var payload: [String: JSONValue] {
        typedPayload.asJSONDictionary()
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case protocolVersion
        case msgId
        case sourceClient
        case generation
        case sentAtMs
        case type
        case butlerInitiated
        case inReplyTo
        case payload
    }

    public init(
        protocolVersion: Int = 1,
        msgId: String,
        sourceClient: SourceClient,
        generation: Int,
        sentAtMs: Int64,
        butlerInitiated: Bool? = nil,
        inReplyTo: String? = nil,
        typedPayload: BridgePayload
    ) {
        self.protocolVersion = protocolVersion
        self.msgId = msgId
        self.sourceClient = sourceClient
        self.generation = generation
        self.sentAtMs = sentAtMs
        self.type = typedPayload.messageType
        self.butlerInitiated = butlerInitiated
        self.inReplyTo = inReplyTo
        self.typedPayload = typedPayload
    }

    public init(from decoder: Decoder) throws {
        try rejectUnknownKeys(
            in: decoder,
            allowed: Set(CodingKeys.allCases.map(\.rawValue)),
            context: "BridgeEnvelope"
        )
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let protocolVersion = try c.decode(Int.self, forKey: .protocolVersion)
        guard protocolVersion == 1 else {
            throw DecodingError.dataCorruptedError(
                forKey: .protocolVersion,
                in: c,
                debugDescription: "Unsupported protocolVersion \(protocolVersion); expected 1"
            )
        }
        let msgId = try c.decode(String.self, forKey: .msgId)
        guard !msgId.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .msgId, in: c, debugDescription: "msgId must be non-empty")
        }
        let sourceClient = try c.decode(SourceClient.self, forKey: .sourceClient)
        let generation = try c.decode(Int.self, forKey: .generation)
        guard generation >= 0 else {
            throw DecodingError.dataCorruptedError(forKey: .generation, in: c, debugDescription: "generation must be >= 0")
        }
        let sentAtMs = try c.decode(Int64.self, forKey: .sentAtMs)
        guard sentAtMs >= 0 else {
            throw DecodingError.dataCorruptedError(forKey: .sentAtMs, in: c, debugDescription: "sentAtMs must be >= 0")
        }
        let type = try c.decode(MessageType.self, forKey: .type)
        let butlerInitiated = try c.decodeIfPresent(Bool.self, forKey: .butlerInitiated)
        let inReplyTo = try c.decodeIfPresent(String.self, forKey: .inReplyTo)
        if let inReplyTo, inReplyTo.isEmpty {
            throw DecodingError.dataCorruptedError(forKey: .inReplyTo, in: c, debugDescription: "inReplyTo must be non-empty when present")
        }
        let typedPayload = try BridgePayload.decode(type: type, from: c, forKey: .payload)

        self.protocolVersion = protocolVersion
        self.msgId = msgId
        self.sourceClient = sourceClient
        self.generation = generation
        self.sentAtMs = sentAtMs
        self.type = type
        self.butlerInitiated = butlerInitiated
        self.inReplyTo = inReplyTo
        self.typedPayload = typedPayload
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(protocolVersion, forKey: .protocolVersion)
        try c.encode(msgId, forKey: .msgId)
        try c.encode(sourceClient, forKey: .sourceClient)
        try c.encode(generation, forKey: .generation)
        try c.encode(sentAtMs, forKey: .sentAtMs)
        try c.encode(type, forKey: .type)
        try c.encodeIfPresent(butlerInitiated, forKey: .butlerInitiated)
        try c.encodeIfPresent(inReplyTo, forKey: .inReplyTo)
        let payloadEncoder = c.superEncoder(forKey: .payload)
        try typedPayload.encode(to: payloadEncoder)
    }
}

// MARK: - Grounded Extraction & Projects Database Contracts

public struct SourceSpan: Sendable, Codable, Equatable {
    public var sourceID: String
    public var lineNumber: Int
    public var quotedText: String

    enum CodingKeys: String, CodingKey {
        case sourceID = "source_id"
        case lineNumber = "line_number"
        case quotedText = "quoted_text"
    }

    public init(sourceID: String, lineNumber: Int, quotedText: String) {
        self.sourceID = sourceID
        self.lineNumber = lineNumber
        self.quotedText = quotedText
    }
}

public struct ExtractedFact: Sendable, Codable, Equatable, Identifiable {
    public var id: String { "\(category):\(value)" }
    public var category: String
    public var value: String
    public var sourceSpan: SourceSpan

    enum CodingKeys: String, CodingKey {
        case category
        case value
        case sourceSpan = "source_span"
    }

    public init(category: String, value: String, sourceSpan: SourceSpan) {
        self.category = category
        self.value = value
        self.sourceSpan = sourceSpan
    }
}

public struct StructuredMeetingExtraction: Sendable, Codable, Equatable {
    public var projectName: String
    public var status: String
    public var owner: String?
    public var dueDate: String?
    public var decisions: [ExtractedFact]
    public var risks: [ExtractedFact]
    public var actionItems: [ExtractedFact]

    enum CodingKeys: String, CodingKey {
        case projectName = "project_name"
        case status
        case owner
        case dueDate = "due_date"
        case decisions
        case risks
        case actionItems = "action_items"
    }

    public init(
        projectName: String,
        status: String,
        owner: String?,
        dueDate: String?,
        decisions: [ExtractedFact],
        risks: [ExtractedFact],
        actionItems: [ExtractedFact]
    ) {
        self.projectName = projectName
        self.status = status
        self.owner = owner
        self.dueDate = dueDate
        self.decisions = decisions
        self.risks = risks
        self.actionItems = actionItems
    }

    /// Enforces 100% source traceability across every extracted fact.
    public var hasCompleteSourceTraceability: Bool {
        let allFacts = decisions + risks + actionItems
        return !allFacts.isEmpty && allFacts.allSatisfy { !$0.sourceSpan.quotedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}

public struct ProjectsDatabaseSchema: Sendable, Codable, Equatable {
    public struct PropertySpec: Sendable, Codable, Equatable {
        public var name: String
        public var type: String
        public var required: Bool
        public var allowedOptions: [String]?

        public init(name: String, type: String, required: Bool, allowedOptions: [String]? = nil) {
            self.name = name
            self.type = type
            self.required = required
            self.allowedOptions = allowedOptions
        }
    }

    public var databaseName: String
    public var properties: [PropertySpec]

    public init(databaseName: String = "Projects", properties: [PropertySpec]) {
        self.databaseName = databaseName
        self.properties = properties
    }

    public static let canonical = ProjectsDatabaseSchema(
        databaseName: "Projects",
        properties: [
            PropertySpec(name: "Project", type: "title", required: true),
            PropertySpec(name: "Status", type: "select", required: true, allowedOptions: ["Not started", "In progress", "Blocked", "Completed"]),
            PropertySpec(name: "Owner", type: "text", required: false),
            PropertySpec(name: "Due date", type: "date", required: false),
            PropertySpec(name: "Decisions", type: "rich_text", required: false),
            PropertySpec(name: "Risks", type: "rich_text", required: false),
            PropertySpec(name: "Action items", type: "rich_text", required: false),
            PropertySpec(name: "Source note", type: "url", required: true),
            PropertySpec(name: "Last updated", type: "date", required: true)
        ]
    )
}

public struct ProjectsRecord: Sendable, Codable, Equatable, Identifiable {
    public var id: String { recordID ?? project }
    public var recordID: String?
    public var project: String
    public var status: String
    public var owner: String?
    public var dueDate: String?
    public var decisions: String?
    public var risks: String?
    public var actionItems: [String]?
    public var sourceNote: String
    public var lastUpdated: String

    enum CodingKeys: String, CodingKey {
        case recordID = "record_id"
        case project = "Project"
        case status = "Status"
        case owner = "Owner"
        case dueDate = "Due date"
        case decisions = "Decisions"
        case risks = "Risks"
        case actionItems = "Action items"
        case sourceNote = "Source note"
        case lastUpdated = "Last updated"
    }

    public init(
        recordID: String? = nil,
        project: String,
        status: String,
        owner: String? = nil,
        dueDate: String? = nil,
        decisions: String? = nil,
        risks: String? = nil,
        actionItems: [String]? = nil,
        sourceNote: String,
        lastUpdated: String
    ) {
        self.recordID = recordID
        self.project = project
        self.status = status
        self.owner = owner
        self.dueDate = dueDate
        self.decisions = decisions
        self.risks = risks
        self.actionItems = actionItems
        self.sourceNote = sourceNote
        self.lastUpdated = lastUpdated
    }
}

public struct FieldDiff: Sendable, Codable, Equatable, Identifiable {
    public var id: String { field }
    public var field: String
    public var fieldType: String
    public var currentValue: String?
    public var proposedValue: String

    public init(field: String, fieldType: String, currentValue: String?, proposedValue: String) {
        self.field = field
        self.fieldType = fieldType
        self.currentValue = currentValue
        self.proposedValue = proposedValue
    }
}

// MARK: - Persistent Connector, Versioning & Telemetry Models (MVP Hardening)

public struct ConnectorConfig: Sendable, Codable, Equatable, Identifiable {
    public var id: String { connectorID }
    public var connectorID: String
    public var enabled: Bool
    public var settings: [String: JSONValue]
    public var updatedAt: String

    enum CodingKeys: String, CodingKey {
        case connectorID = "connector_id"
        case enabled
        case settings
        case updatedAt = "updated_at"
    }

    public init(connectorID: String, enabled: Bool = true, settings: [String: JSONValue] = [:], updatedAt: String) {
        self.connectorID = connectorID
        self.enabled = enabled
        self.settings = settings
        self.updatedAt = updatedAt
    }
}

public struct ObservedTransition: Sendable, Codable, Equatable, Identifiable {
    public var id: String { transitionID }
    public var transitionID: String
    public var consentGeneration: Int
    public var sourceContextKey: String
    public var targetContextKey: String
    public var capturedAt: String

    enum CodingKeys: String, CodingKey {
        case transitionID = "transition_id"
        case consentGeneration = "consent_generation"
        case sourceContextKey = "source_context_key"
        case targetContextKey = "target_context_key"
        case capturedAt = "captured_at"
    }

    public init(
        transitionID: String,
        consentGeneration: Int,
        sourceContextKey: String,
        targetContextKey: String,
        capturedAt: String
    ) {
        self.transitionID = transitionID
        self.consentGeneration = consentGeneration
        self.sourceContextKey = sourceContextKey
        self.targetContextKey = targetContextKey
        self.capturedAt = capturedAt
    }
}

public struct WorkflowVersionRecord: Sendable, Codable, Equatable, Identifiable {
    public var id: String { versionID }
    public var versionID: String
    public var workflowID: String
    public var version: Int
    public var workflow: Workflow
    public var reason: String
    public var createdAt: String

    enum CodingKeys: String, CodingKey {
        case versionID = "version_id"
        case workflowID = "workflow_id"
        case version
        case workflow
        case reason
        case createdAt = "created_at"
    }

    public init(versionID: String, workflowID: String, version: Int, workflow: Workflow, reason: String, createdAt: String) {
        self.versionID = versionID
        self.workflowID = workflowID
        self.version = version
        self.workflow = workflow
        self.reason = reason
        self.createdAt = createdAt
    }
}

public struct PromptVersionRecord: Sendable, Codable, Equatable, Identifiable {
    public var id: String { versionID }
    public var versionID: String
    public var toolName: String
    public var version: Int
    public var promptTemplate: String
    public var createdAt: String

    enum CodingKeys: String, CodingKey {
        case versionID = "version_id"
        case toolName = "tool_name"
        case version
        case promptTemplate = "prompt_template"
        case createdAt = "created_at"
    }

    public init(versionID: String, toolName: String, version: Int, promptTemplate: String, createdAt: String) {
        self.versionID = versionID
        self.toolName = toolName
        self.version = version
        self.promptTemplate = promptTemplate
        self.createdAt = createdAt
    }
}

public struct TelemetryEvent: Sendable, Codable, Equatable, Identifiable {
    public var id: String { eventID }
    public var eventID: String
    public var category: String
    public var metricName: String
    public var valueMs: Double?
    public var count: Int?
    public var tags: [String: String]
    public var timestampMs: Int64

    enum CodingKeys: String, CodingKey {
        case eventID = "event_id"
        case category
        case metricName = "metric_name"
        case valueMs = "value_ms"
        case count
        case tags
        case timestampMs = "timestamp_ms"
    }

    public init(
        eventID: String = UUID().uuidString,
        category: String,
        metricName: String,
        valueMs: Double? = nil,
        count: Int? = nil,
        tags: [String: String] = [:],
        timestampMs: Int64
    ) {
        self.eventID = eventID
        self.category = category
        self.metricName = metricName
        self.valueMs = valueMs
        self.count = count
        self.tags = tags
        self.timestampMs = timestampMs
    }
}
