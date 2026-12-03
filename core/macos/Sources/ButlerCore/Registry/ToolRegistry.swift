import Foundation

/// Strict allow-listed registry of v1 tools and 6-step pre-call execution gate.
public final class ToolRegistry: Sendable {
    public enum GateError: Error, Sendable, Equatable {
        case forbiddenTool(String)
        case toolNotRegistered(String)
        case invalidArguments(String)
        case unmetDependencies([String])
        case unmetPreconditions([String])
        case approvalRequired(stepID: String, tool: String, risk: RiskLevel)
        case approvalRejected(stepID: String, tool: String)
    }

    public struct GateDecision: Sendable, Equatable {
        public let intendedCall: ToolCall
        public let canExecuteImmediately: Bool
        public let deduplicatedResult: [String: JSONValue]?
    }

    private static let forbiddenPrefixes = ["email.send", "payment.", "database.delete", "shell.exec"]

    public let toolsByName: [String: ToolMetadata]

    public init(tools: [ToolMetadata] = ToolRegistry.canonicalV1Tools()) {
        var map: [String: ToolMetadata] = [:]
        for tool in tools {
            map[tool.name] = tool
        }
        self.toolsByName = map
    }

    public func metadata(for toolName: String) -> ToolMetadata? {
        toolsByName[toolName]
    }

    public static func makeIdempotencyKey(taskID: String, targetRecord: String, operation: String) -> String {
        let sanitizedTarget = targetRecord.replacingOccurrences(of: " ", with: "_").lowercased()
        return "\(taskID):\(sanitizedTarget):\(operation)"
    }

    /// Executes the mandatory 6-step pre-call gate:
    /// 1. Confirm tool is allow-listed (and not forbidden)
    /// 2. Validate arguments against Input JSON Schema
    /// 3. Check `depends_on` completed and preconditions satisfied
    /// 4. Determine approval requirement (`read`, `low_risk_write`, `high_risk_write`)
    /// 5. Log intended `ToolCall` in audit store
    /// 6. Authorize execution only after required approval (deduplicating via `idempotency_key`)
    public func evaluatePreCallGate(
        step: PlanStep,
        runID: String,
        taskID: String,
        targetRecord: String,
        arguments: [String: JSONValue],
        completedStepIDs: Set<String>,
        satisfiedPreconditions: Set<String>,
        approvalStatus: ApprovalStatus,
        clock: ClockPort,
        store: StorePort
    ) async throws -> GateDecision {
        // Step 1: Allow-list & forbidden check
        if Self.forbiddenPrefixes.contains(where: { step.tool.hasPrefix($0) }) {
            throw GateError.forbiddenTool(step.tool)
        }
        guard let meta = toolsByName[step.tool] else {
            throw GateError.toolNotRegistered(step.tool)
        }

        // Step 2: Argument validation against Input JSON Schema
        let validationStatus: ArgumentValidationStatus
        do {
            try JSONSchemaValidator.validate(payload: .object(arguments), against: meta.inputSchema)
            validationStatus = .passed
        } catch let err as JSONSchemaValidator.ValidationError {
            let failedCall = ToolCall(
                callID: UUID().uuidString,
                runID: runID,
                stepID: step.stepID,
                tool: meta.name,
                connector: meta.connector,
                arguments: arguments,
                argumentValidation: .failed,
                riskLevel: meta.riskLevel,
                requiresApproval: meta.riskLevel != .read || step.approvalRequired,
                approvalStatus: approvalStatus,
                idempotencyKey: Self.makeIdempotencyKey(taskID: taskID, targetRecord: targetRecord, operation: meta.name),
                error: ["validation_error": .string(err.message)],
                startedAt: clock.iso8601Now()
            )
            try await store.appendToolCall(failedCall)
            throw GateError.invalidArguments(err.message)
        }

        // Step 3: Check dependencies & preconditions
        let missingDeps = step.dependsOn.filter { !completedStepIDs.contains($0) }
        if !missingDeps.isEmpty {
            throw GateError.unmetDependencies(missingDeps)
        }
        let missingPreconditions = step.preconditions.filter { !satisfiedPreconditions.contains($0) }
        if !missingPreconditions.isEmpty {
            throw GateError.unmetPreconditions(missingPreconditions)
        }

        // Step 4: Determine approval requirement
        let requiresApproval = meta.riskLevel != .read || step.approvalRequired
        let effectiveApprovalStatus: ApprovalStatus = requiresApproval ? approvalStatus : .notRequired
        let idempotencyKey = Self.makeIdempotencyKey(taskID: taskID, targetRecord: targetRecord, operation: meta.name)

        // Check prior idempotent execution if already completed
        if let existing = try await store.findToolCall(idempotencyKey: idempotencyKey),
           let priorResult = existing.result {
            return GateDecision(intendedCall: existing, canExecuteImmediately: false, deduplicatedResult: priorResult)
        }

        // Step 5: Log intended ToolCall before execution
        let intendedCall = ToolCall(
            callID: UUID().uuidString,
            runID: runID,
            stepID: step.stepID,
            tool: meta.name,
            connector: meta.connector,
            arguments: arguments,
            argumentValidation: validationStatus,
            riskLevel: meta.riskLevel,
            requiresApproval: requiresApproval,
            approvalStatus: effectiveApprovalStatus,
            idempotencyKey: idempotencyKey,
            startedAt: clock.iso8601Now()
        )
        try await store.appendToolCall(intendedCall)
        try await store.appendAuditEvent(AuditEvent(
            eventID: UUID().uuidString,
            timestamp: clock.iso8601Now(),
            eventType: "tool.gate_logged",
            summary: "Pre-call gate logged \(meta.name) (\(meta.riskLevel.rawValue), approval=\(effectiveApprovalStatus.rawValue))"
        ))

        // Step 6: Enforce approval gate before execution
        if requiresApproval {
            switch effectiveApprovalStatus {
            case .approved:
                return GateDecision(intendedCall: intendedCall, canExecuteImmediately: true, deduplicatedResult: nil)
            case .rejected, .expired:
                throw GateError.approvalRejected(stepID: step.stepID, tool: meta.name)
            case .pending, .notRequired:
                throw GateError.approvalRequired(stepID: step.stepID, tool: meta.name, risk: meta.riskLevel)
            }
        }

        return GateDecision(intendedCall: intendedCall, canExecuteImmediately: true, deduplicatedResult: nil)
    }

    // MARK: - Canonical 19 v1 Tools (15 Metadata Fields Each)

    public static func canonicalV1Tools() -> [ToolMetadata] {
        func makeSchema(required: [String], props: [String: JSONValue]) -> [String: JSONValue] {
            [
                "type": .string("object"),
                "required": .array(required.map { .string($0) }),
                "properties": .object(props),
                "additionalProperties": .bool(true)
            ]
        }

        func makeTool(
            name: String,
            connector: String,
            description: String,
            requiredArgs: [String],
            argProps: [String: [String: JSONValue]],
            risk: RiskLevel,
            permissions: [String],
            approvalPolicy: String,
            undo: String
        ) -> ToolMetadata {
            ToolMetadata(
                name: name,
                connector: connector,
                description: description,
                inputSchema: makeSchema(required: requiredArgs, props: argProps.mapValues { .object($0) }),
                outputSchema: ["type": .string("object")],
                riskLevel: risk,
                requiredPermissions: permissions,
                approvalPolicy: approvalPolicy,
                retryPolicy: RetryPolicy(maxAttempts: 1, backoffMs: 250),
                timeout: 15_000,
                idempotencyBehavior: "idempotent_key",
                undoStrategy: undo,
                rateLimit: ["requests_per_minute": .int(30)],
                authenticationRequirements: connector == "llm" ? ["keychain_gemini_api_key"] : [],
                failureStates: ["validation_error", "rejected", "timeout", "unavailable"]
            )
        }

        return [
            // LLM Tools
            makeTool(
                name: "llm.extract_structured_data",
                connector: "llm",
                description: "Extract decisions, owners, dates, risks, and action items with source spans",
                requiredArgs: ["note_text", "source_id"],
                argProps: ["note_text": ["type": .string("string"), "minLength": .int(1)], "source_id": ["type": .string("string")]],
                risk: .read,
                permissions: ["llm.invoke"],
                approvalPolicy: "none",
                undo: "none"
            ),
            makeTool(
                name: "llm.summarize",
                connector: "llm",
                description: "Summarize source material",
                requiredArgs: ["text"],
                argProps: ["text": ["type": .string("string"), "minLength": .int(1)]],
                risk: .read,
                permissions: ["llm.invoke"],
                approvalPolicy: "none",
                undo: "none"
            ),
            makeTool(
                name: "llm.draft_document",
                connector: "llm",
                description: "Create a project update draft",
                requiredArgs: ["project_name"],
                argProps: ["project_name": ["type": .string("string"), "minLength": .int(1)]],
                risk: .lowRiskWrite,
                permissions: ["llm.invoke"],
                approvalPolicy: "preview_and_approval",
                undo: "discard_draft"
            ),
            makeTool(
                name: "llm.critique_draft",
                connector: "llm",
                description: "Check completeness and consistency of a draft",
                requiredArgs: ["draft_text"],
                argProps: ["draft_text": ["type": .string("string"), "minLength": .int(1)]],
                risk: .read,
                permissions: ["llm.invoke"],
                approvalPolicy: "none",
                undo: "none"
            ),
            makeTool(
                name: "llm.map_fields",
                connector: "llm",
                description: "Map extracted facts to Projects database fields",
                requiredArgs: ["project_name"],
                argProps: ["project_name": ["type": .string("string"), "minLength": .int(1)]],
                risk: .lowRiskWrite,
                permissions: ["llm.invoke"],
                approvalPolicy: "preview_and_approval",
                undo: "discard_mapping"
            ),

            // Notes Tools
            makeTool(
                name: "notes.read_note",
                connector: "notes",
                description: "Read a user-selected note",
                requiredArgs: ["note_path"],
                argProps: ["note_path": ["type": .string("string"), "minLength": .int(1)]],
                risk: .read,
                permissions: ["notes.read"],
                approvalPolicy: "context_consent",
                undo: "none"
            ),
            makeTool(
                name: "notes.search_notes",
                connector: "notes",
                description: "Find related notes in user-authorized folder",
                requiredArgs: ["query"],
                argProps: ["query": ["type": .string("string"), "minLength": .int(1)]],
                risk: .read,
                permissions: ["notes.read"],
                approvalPolicy: "context_consent",
                undo: "none"
            ),
            makeTool(
                name: "notes.create_note",
                connector: "notes",
                description: "Create a local note inside authorized folder",
                requiredArgs: ["title", "content"],
                argProps: ["title": ["type": .string("string"), "minLength": .int(1)], "content": ["type": .string("string")]],
                risk: .lowRiskWrite,
                permissions: ["notes.write"],
                approvalPolicy: "preview_and_approval",
                undo: "delete_created_draft"
            ),
            makeTool(
                name: "notes.append_to_note",
                connector: "notes",
                description: "Append text to an existing user-selected note",
                requiredArgs: ["note_path", "content"],
                argProps: ["note_path": ["type": .string("string"), "minLength": .int(1)], "content": ["type": .string("string")]],
                risk: .lowRiskWrite,
                permissions: ["notes.write"],
                approvalPolicy: "preview_and_approval",
                undo: "snapshot"
            ),

            // Database Tools
            makeTool(
                name: "database.describe_schema",
                connector: "database",
                description: "Read Projects database schema before mapping or writing",
                requiredArgs: ["database_name"],
                argProps: ["database_name": ["type": .string("string"), "minLength": .int(1)]],
                risk: .read,
                permissions: ["database.read"],
                approvalPolicy: "connector_consent",
                undo: "none"
            ),
            makeTool(
                name: "database.query_records",
                connector: "database",
                description: "Search existing records in Projects database",
                requiredArgs: ["database_name"],
                argProps: ["database_name": ["type": .string("string"), "minLength": .int(1)]],
                risk: .read,
                permissions: ["database.read"],
                approvalPolicy: "connector_consent",
                undo: "none"
            ),
            makeTool(
                name: "database.read_page",
                connector: "database",
                description: "Read a single Projects record",
                requiredArgs: ["record_id"],
                argProps: ["record_id": ["type": .string("string"), "minLength": .int(1)]],
                risk: .read,
                permissions: ["database.read"],
                approvalPolicy: "connector_consent",
                undo: "none"
            ),
            makeTool(
                name: "database.create_page",
                connector: "database",
                description: "Create a new record in Projects database",
                requiredArgs: ["Project", "Status", "Source note", "Last updated"],
                argProps: [
                    "Project": ["type": .string("string"), "minLength": .int(1)],
                    "Status": ["type": .string("string"), "enum": .array([.string("Not started"), .string("In progress"), .string("Blocked"), .string("Completed")])],
                    "Source note": ["type": .string("string"), "minLength": .int(1)],
                    "Last updated": ["type": .string("string"), "minLength": .int(1)]
                ],
                risk: .highRiskWrite,
                permissions: ["database.write"],
                approvalPolicy: "explicit_approval",
                undo: "snapshot"
            ),
            makeTool(
                name: "database.update_page_properties",
                connector: "database",
                description: "Update an existing Projects record after field-level diff approval",
                requiredArgs: ["record_id", "Project", "Status", "Source note", "Last updated"],
                argProps: [
                    "record_id": ["type": .string("string"), "minLength": .int(1)],
                    "Project": ["type": .string("string"), "minLength": .int(1)],
                    "Status": ["type": .string("string"), "enum": .array([.string("Not started"), .string("In progress"), .string("Blocked"), .string("Completed")])],
                    "Source note": ["type": .string("string"), "minLength": .int(1)],
                    "Last updated": ["type": .string("string"), "minLength": .int(1)]
                ],
                risk: .highRiskWrite,
                permissions: ["database.write"],
                approvalPolicy: "explicit_approval",
                undo: "snapshot"
            ),
            makeTool(
                name: "database.append_page_content",
                connector: "database",
                description: "Append follow-up content to an existing Projects record",
                requiredArgs: ["record_id", "content"],
                argProps: ["record_id": ["type": .string("string"), "minLength": .int(1)], "content": ["type": .string("string")]],
                risk: .highRiskWrite,
                permissions: ["database.write"],
                approvalPolicy: "explicit_approval",
                undo: "snapshot"
            ),

            // Web Tools
            makeTool(
                name: "web.capture_selection",
                connector: "web",
                description: "Capture user-selected text from active browser tab",
                requiredArgs: ["tab_id"],
                argProps: ["tab_id": ["type": .string("integer")]],
                risk: .read,
                permissions: ["activeTab"],
                approvalPolicy: "explicit_invocation",
                undo: "none"
            ),
            makeTool(
                name: "web.read_page_context",
                connector: "web",
                description: "Read page title, URL, and visible text on explicit invocation",
                requiredArgs: ["tab_id"],
                argProps: ["tab_id": ["type": .string("integer")]],
                risk: .read,
                permissions: ["activeTab"],
                approvalPolicy: "explicit_invocation",
                undo: "none"
            ),
            makeTool(
                name: "web.open_url",
                connector: "web",
                description: "Open an allow-listed https or localhost URL",
                requiredArgs: ["url"],
                argProps: ["url": ["type": .string("string"), "minLength": .int(8)]],
                risk: .read,
                permissions: [],
                approvalPolicy: "user_action",
                undo: "none"
            ),
            makeTool(
                name: "web.draft_content",
                connector: "web",
                description: "Stage draft text into a supported web connector without submitting",
                requiredArgs: ["connector_id", "draft_text"],
                argProps: ["connector_id": ["type": .string("string")], "draft_text": ["type": .string("string")]],
                risk: .lowRiskWrite,
                permissions: ["activeTab"],
                approvalPolicy: "preview_and_approval",
                undo: "discard_draft"
            ),

            // Guided Goals (ADR-0009): the only effect a goal has outside Butler's store.
            makeTool(
                name: "goals.export_document",
                connector: "goals",
                description: "Write a goal document as a new Markdown file in an authorized folder; never overwrites",
                requiredArgs: ["goal_id", "document_id", "folder"],
                argProps: [
                    "goal_id": ["type": .string("string"), "minLength": .int(1)],
                    "document_id": ["type": .string("string"), "minLength": .int(1)],
                    "folder": ["type": .string("string"), "minLength": .int(1)]
                ],
                risk: .lowRiskWrite,
                permissions: ["notes.write"],
                approvalPolicy: "preview_and_approval",
                undo: "delete_created_draft"
            ),
            // Intelligence runtime tools (P5.6): proposable by a model, executed only through this gate.
            // `goals.create` proposes a suggested goal from Ask; it is unrelated to Guided Goals.
            makeTool(
                name: "memory.search",
                connector: "butler",
                description: "Search the person's saved conversations, project records, and authorized notes (read-only)",
                requiredArgs: ["query"],
                argProps: ["query": ["type": .string("string"), "maxLength": .int(500)],
                           "limit": ["type": .string("integer"), "minimum": .int(1), "maximum": .int(10)]],
                risk: .read,
                permissions: ["cloud_inference_consent"],
                approvalPolicy: "none",
                undo: "none"
            ),
            makeTool(
                name: "goals.create",
                connector: "butler",
                description: "Propose a guided goal (title, objective, ordered steps). Butler shows it to the person, who approves or declines it",
                requiredArgs: ["title", "objective", "steps"],
                argProps: ["title": ["type": .string("string"), "maxLength": .int(120)],
                           "objective": ["type": .string("string"), "maxLength": .int(1000)],
                           "steps": ["type": .string("array"), "minItems": .int(1), "maxItems": .int(20)]],
                risk: .lowRiskWrite,
                permissions: ["cloud_inference_consent"],
                approvalPolicy: "user_confirmation",
                undo: "delete_goal"
            ),
            makeTool(
                name: "memory.note.propose",
                connector: "butler",
                description: "Suggest a durable lesson, decision or fact the person stated, for Butler to remember. Butler shows it to the person, who approves, edits or declines it; nothing is stored before that",
                requiredArgs: ["kind", "text", "sourceRefs"],
                argProps: ["kind": ["type": .string("string"), "enum": .array([.string("lesson"), .string("decision"), .string("fact")])],
                           "text": ["type": .string("string"), "minLength": .int(1), "maxLength": .int(500)],
                           "sourceRefs": ["type": .string("array"), "maxItems": .int(5),
                                          "items": .object(["type": .string("string"), "maxLength": .int(256)])]],
                risk: .lowRiskWrite,
                permissions: ["cloud_inference_consent"],
                approvalPolicy: "user_confirmation",
                undo: "delete_lesson"
            ),
            makeTool(
                name: "goals.manual_step",
                connector: "butler",
                description: "A guided-goal step the person performs themselves; Butler only tracks its status",
                requiredArgs: [],
                argProps: [:],
                risk: .read,
                permissions: [],
                approvalPolicy: "none",
                undo: "none"
            )
        ]
    }
}
