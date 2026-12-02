import ButlerCore
import Foundation

/// The meeting-note → project-update review pipeline: plan, read, diff, approve or reject.
/// Every write still goes through the ToolRegistry gate with an idempotency key.
extension ButlerConsoleViewModel {
    /// Reads the note, extracts facts, checks the schema and builds the field diff in one go.
    public func prepareUpdate() async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        await preparePlan()
        await runReadStepsAndBuildDiff()
    }

    public func startReview() {
        reviewPhase = fieldDiffs.isEmpty ? .note : .changes
        open(.review)
    }

    public func preparePlan() async {
        let task = TaskEnvelope(
            taskID: "task_\(UUID().uuidString.prefix(8))",
            intent: "Meeting note to project update",
            origin: TaskOrigin(surface: .macos, app: "Butler", documentID: sourceRef),
            inputs: [TaskInput(inputID: "in_1", type: .text, source: sourceRef, contentRef: sourceRef)],
            plan: planSteps,
            status: .draft
        )
        activeTask = task
        try? await store.saveTask(task)
        try? await store.appendAuditEvent(AuditEvent(
            eventID: UUID().uuidString,
            timestamp: clock.iso8601Now(),
            eventType: "plan.created",
            summary: "Prepared \(planSteps.count)-step DAG plan for \(task.intent)"
        ))
        await refreshPersistedViews()
    }

    public func runReadStepsAndBuildDiff() async {
        do {
            _ = try WorkflowPlanner.validateDAG(planSteps, registry: registry)
            let taskID = activeTask?.taskID ?? "task_\(UUID().uuidString.prefix(8))"
            let runID = "run_\(UUID().uuidString.prefix(8))"
            var completed = Set<String>()
            var preconditions: Set<String> = ["context_consent_granted", "database_connector_ready"]

            // Gate Step 1 (if present): notes.read_note
            if let readStep = planSteps.first(where: { $0.tool == "notes.read_note" }) {
                _ = try await registry.evaluatePreCallGate(
                    step: readStep,
                    runID: runID,
                    taskID: taskID,
                    targetRecord: "note",
                    arguments: ["note_path": .string(sourceRef)],
                    completedStepIDs: completed,
                    satisfiedPreconditions: preconditions,
                    approvalStatus: .notRequired,
                    clock: clock,
                    store: store
                )
                completed.insert(readStep.stepID)
            }

            // Gate Step 2: llm.extract_structured_data
            if let extractStep = planSteps.first(where: { $0.tool == "llm.extract_structured_data" }) {
                _ = try await registry.evaluatePreCallGate(
                    step: extractStep,
                    runID: runID,
                    taskID: taskID,
                    targetRecord: "extraction",
                    arguments: ["note_text": .string(rawNoteText), "source_id": .string(sourceRef)],
                    completedStepIDs: completed,
                    satisfiedPreconditions: preconditions,
                    approvalStatus: .notRequired,
                    clock: clock,
                    store: store
                )
                completed.insert(extractStep.stepID)
            }

            let client: LLMClientPort = hasGeminiCredential ? geminiLLM : mockLLM
            let extracted = try await client.extractStructuredFacts(noteText: rawNoteText, sourceID: sourceRef)
            let draft = try await client.draftProjectUpdate(extraction: extracted, templateHint: nil)
            let critique = try await client.critiqueDraft(draft: draft, extraction: extracted)

            // Gate Step 3: database.describe_schema
            if let schemaStep = planSteps.first(where: { $0.tool == "database.describe_schema" }) {
                _ = try await registry.evaluatePreCallGate(
                    step: schemaStep,
                    runID: runID,
                    taskID: taskID,
                    targetRecord: "Projects",
                    arguments: ["database_name": .string("Projects")],
                    completedStepIDs: completed,
                    satisfiedPreconditions: preconditions,
                    approvalStatus: .notRequired,
                    clock: clock,
                    store: store
                )
                completed.insert(schemaStep.stepID)
            }

            let schema = try await projectsDB.describeSchema()
            preconditions.insert("schema_inspected")
            let matches = try await projectsDB.queryRecords(matchingProject: extracted.projectName)
            let diffTuple = try WorkflowPlanner.buildFieldDiff(
                extraction: extracted,
                sourceNoteRef: sourceRef,
                existingRecord: matches.first,
                liveSchema: schema,
                timestampISO: clock.iso8601Now()
            )

            extraction = extracted
            draftUpdate = draft
            draftCritique = critique
            proposedRecord = diffTuple.proposedRecord
            fieldDiffs = diffTuple.diffs
            originalFieldValues = Dictionary(uniqueKeysWithValues: diffTuple.diffs.map { ($0.field, $0.proposedValue) })

            if var task = activeTask {
                task.status = .awaitingApproval
                activeTask = task
                try? await store.saveTask(task)
            }

            statusBanner = "Schema verified · Awaiting explicit approval"
            try? await store.appendAuditEvent(AuditEvent(
                eventID: UUID().uuidString,
                timestamp: clock.iso8601Now(),
                eventType: "review.diff_ready",
                summary: "Generated grounded extraction & Projects diff for \(extracted.projectName)"
            ))
            await refreshPersistedViews()
            reviewPhase = .changes
        } catch {
            statusBanner = "Blocked: \(error.localizedDescription)"
        }
    }

    public func approveAndCommitWrite() async {
        guard var record = proposedRecord else { return }
        for diff in fieldDiffs {
            switch diff.field {
            case "Project": record.project = diff.proposedValue
            case "Status": record.status = diff.proposedValue
            case "Owner": record.owner = diff.proposedValue.isEmpty ? nil : diff.proposedValue
            case "Due date": record.dueDate = diff.proposedValue.isEmpty ? nil : diff.proposedValue
            case "Decisions": record.decisions = diff.proposedValue.isEmpty ? nil : diff.proposedValue
            case "Risks": record.risks = diff.proposedValue.isEmpty ? nil : diff.proposedValue
            case "Action items":
                let items = diff.proposedValue.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                record.actionItems = items.isEmpty ? nil : items
            case "Source note": record.sourceNote = diff.proposedValue
            default: break
            }
        }

        let taskID = activeTask?.taskID ?? "task_manual"
        let runID = "run_\(UUID().uuidString.prefix(8))"
        let isCreate = record.recordID == nil
        let targetID = record.recordID ?? "proj_q3_onboarding"
        let opName = isCreate ? "database.create_page" : "database.update_page_properties"
        let idempotencyKey = ToolRegistry.makeIdempotencyKey(taskID: taskID, targetRecord: targetID, operation: opName)

        do {
            let writeStep = PlanStep(
                stepID: "step_5_write_project",
                tool: opName,
                purpose: "Write approved Projects record",
                riskLevel: .highRiskWrite,
                approvalRequired: true
            )
            var writeArgs: [String: JSONValue] = [
                "Project": .string(record.project),
                "Status": .string(record.status),
                "Source note": .string(record.sourceNote),
                "Last updated": .string(record.lastUpdated)
            ]
            if !isCreate {
                writeArgs["record_id"] = .string(targetID)
            }

            let decision = try await registry.evaluatePreCallGate(
                step: writeStep,
                runID: runID,
                taskID: taskID,
                targetRecord: targetID,
                arguments: writeArgs,
                completedStepIDs: [],
                satisfiedPreconditions: ["schema_inspected", "user_diff_approved"],
                approvalStatus: .approved,
                clock: clock,
                store: store
            )

            if let dedup = decision.deduplicatedResult {
                statusBanner = "Deduplicated idempotent write (\(idempotencyKey)) · \(dedup.count) fields"
                return
            }

            _ = try await projectsDB.describeSchema()
            if !isCreate {
                let res = try await projectsDB.updatePageProperties(recordID: targetID, record: record, idempotencyKey: idempotencyKey)
                proposedRecord = res.updated
            } else {
                proposedRecord = try await projectsDB.createPage(record, idempotencyKey: idempotencyKey)
            }

            // Record completed ToolCall with result for future idempotency deduplication
            var completedCall = decision.intendedCall
            completedCall.result = ["status": .string("committed"), "record_id": .string(targetID)]
            completedCall.completedAt = clock.iso8601Now()
            try? await store.appendToolCall(completedCall)

            // Capture opt-in LearningSignals ONLY when learning is explicitly enabled
            var signals: [LearningSignal] = []
            if learningEnabled {
                for diff in fieldDiffs {
                    let initial = originalFieldValues[diff.field] ?? diff.proposedValue
                    if initial != diff.proposedValue {
                        let sig = LearningSignal(
                            signalID: UUID().uuidString,
                            runID: runID,
                            workflowID: activeTask?.workflowID,
                            stepID: "step_5_write_project",
                            field: diff.field,
                            modelOutput: initial,
                            userCorrection: diff.proposedValue,
                            correctionType: .edit,
                            lesson: "User edited \(diff.field) before approval",
                            createdAt: clock.iso8601Now()
                        )
                        signals.append(sig)
                        try? await store.appendLearningSignal(sig)
                    }
                }
            }

            let run = WorkflowRun(
                runID: runID,
                taskID: taskID,
                workflowID: activeTask?.workflowID,
                startedAt: clock.iso8601Now(),
                completedAt: clock.iso8601Now(),
                status: .completed,
                plan: planSteps,
                toolCalls: [completedCall],
                userEdits: signals,
                outcome: ["record_id": .string(targetID)]
            )
            try? await store.saveRun(run)

            if var task = activeTask {
                task.status = .completed
                activeTask = task
                try? await store.saveTask(task)
            }

            statusBanner = "Project updated. You can roll it back from Activity."
            reviewPhase = .done
            try? await store.appendAuditEvent(AuditEvent(
                eventID: UUID().uuidString,
                timestamp: clock.iso8601Now(),
                eventType: "approval.approved",
                actor: "user",
                summary: "Approved Projects DB write for \(record.project) with rollback snapshot"
            ))
            await refreshPersistedViews()
        } catch {
            statusBanner = "Write failed safely: \(error.localizedDescription)"
        }
    }

    public func rejectWrite() async {
        statusBanner = "Nothing was written"
        reviewPhase = .note
        fieldDiffs = []
        if var task = activeTask {
            task.status = .cancelled
            activeTask = task
            try? await store.saveTask(task)
        }
        try? await store.appendAuditEvent(AuditEvent(
            eventID: UUID().uuidString,
            timestamp: clock.iso8601Now(),
            eventType: "approval.rejected",
            actor: "user",
            summary: "Rejected proposed Projects DB write"
        ))
        await refreshPersistedViews()
    }

    public func rollbackProjectRecord(id: String) async {
        do {
            if let restored = try await projectsDB.rollbackLatestWrite(recordID: id) {
                proposedRecord = restored
                statusBanner = "Rolled back \(restored.project) to pre-write snapshot"
                try? await store.appendAuditEvent(AuditEvent(
                    eventID: UUID().uuidString,
                    timestamp: clock.iso8601Now(),
                    eventType: "database.rollback",
                    actor: "user",
                    summary: "Rolled back Projects record \(id) to pre-write snapshot"
                ))
                await refreshPersistedViews()
            } else {
                statusBanner = "No rollback snapshot available for \(id)"
            }
        } catch {
            statusBanner = "Rollback failed: \(error.localizedDescription)"
        }
    }
}
