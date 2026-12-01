import Foundation

/// Validates DAG plans, enforces `database.describe_schema` before mapping/writes,
/// and constructs the canonical "Meeting note to project update" workflow plan.
public enum WorkflowPlanner {
    public enum PlanError: Error, Sendable, Equatable {
        case emptyPlan
        case duplicateStepID(String)
        case unknownTool(String)
        case missingDependency(stepID: String, dependency: String)
        case cycleDetected
        case schemaInspectionMissingBeforeWrite
        case schemaMismatch(String)
        case missingSourceTraceability
    }

    public static func validateDAG(_ steps: [PlanStep], registry: ToolRegistry) throws -> [PlanStep] {
        guard !steps.isEmpty else { throw PlanError.emptyPlan }

        var byID: [String: PlanStep] = [:]
        for step in steps {
            if byID[step.stepID] != nil {
                throw PlanError.duplicateStepID(step.stepID)
            }
            guard registry.metadata(for: step.tool) != nil else {
                throw PlanError.unknownTool(step.tool)
            }
            byID[step.stepID] = step
        }

        // Validate dependency existence
        for step in steps {
            for dep in step.dependsOn where byID[dep] == nil {
                throw PlanError.missingDependency(stepID: step.stepID, dependency: dep)
            }
        }

        // Kahn's algorithm for deterministic topological order & cycle detection
        var inDegree: [String: Int] = [:]
        var dependents: [String: [String]] = [:]
        for step in steps {
            inDegree[step.stepID] = step.dependsOn.count
            for dep in step.dependsOn {
                dependents[dep, default: []].append(step.stepID)
            }
        }

        var queue = steps.filter { (inDegree[$0.stepID] ?? 0) == 0 }.map(\.stepID)
        var ordered: [PlanStep] = []

        while !queue.isEmpty {
            let current = queue.removeFirst()
            if let step = byID[current] {
                ordered.append(step)
            }
            for next in dependents[current] ?? [] {
                inDegree[next, default: 0] -= 1
                if inDegree[next] == 0 {
                    queue.append(next)
                }
            }
        }

        guard ordered.count == steps.count else {
            throw PlanError.cycleDetected
        }

        // Enforce 09-database-integration rule: describe_schema must precede any database write
        let hasDBWrite = ordered.contains {
            $0.tool == "database.create_page" || $0.tool == "database.update_page_properties" || $0.tool == "database.append_page_content"
        }
        if hasDBWrite {
            guard let schemaIndex = ordered.firstIndex(where: { $0.tool == "database.describe_schema" }),
                  let firstWriteIndex = ordered.firstIndex(where: { $0.tool.hasPrefix("database.") && $0.riskLevel == .highRiskWrite }),
                  schemaIndex < firstWriteIndex
            else {
                throw PlanError.schemaInspectionMissingBeforeWrite
            }
        }

        return ordered
    }

    /// Validates extracted meeting facts for 100% source traceability and builds a field-level diff
    /// only after checking against the live `ProjectsDatabaseSchema`.
    public static func buildFieldDiff(
        extraction: StructuredMeetingExtraction,
        sourceNoteRef: String,
        existingRecord: ProjectsRecord?,
        liveSchema: ProjectsDatabaseSchema,
        timestampISO: String
    ) throws -> (proposedRecord: ProjectsRecord, diffs: [FieldDiff]) {
        guard extraction.hasCompleteSourceTraceability else {
            throw PlanError.missingSourceTraceability
        }

        let propsByName = Dictionary(uniqueKeysWithValues: liveSchema.properties.map { ($0.name, $0) })
        for requiredProp in ["Project", "Status", "Source note", "Last updated"] {
            guard propsByName[requiredProp] != nil else {
                throw PlanError.schemaMismatch("Live database schema missing required property '\(requiredProp)'")
            }
        }

        if let statusProp = propsByName["Status"],
           let allowed = statusProp.allowedOptions,
           !allowed.contains(extraction.status) {
            throw PlanError.schemaMismatch("Status '\(extraction.status)' not in live schema options \(allowed)")
        }

        let decisionsText = extraction.decisions.map(\.value).joined(separator: "; ")
        let risksText = extraction.risks.map(\.value).joined(separator: "; ")
        let actionsList = extraction.actionItems.map(\.value)

        let proposed = ProjectsRecord(
            recordID: existingRecord?.recordID,
            project: extraction.projectName,
            status: extraction.status,
            owner: extraction.owner,
            dueDate: extraction.dueDate,
            decisions: decisionsText.isEmpty ? nil : decisionsText,
            risks: risksText.isEmpty ? nil : risksText,
            actionItems: actionsList.isEmpty ? nil : actionsList,
            sourceNote: sourceNoteRef,
            lastUpdated: timestampISO
        )

        let diffs: [FieldDiff] = [
            FieldDiff(field: "Project", fieldType: "Title", currentValue: existingRecord?.project, proposedValue: proposed.project),
            FieldDiff(field: "Status", fieldType: "Select", currentValue: existingRecord?.status, proposedValue: proposed.status),
            FieldDiff(field: "Owner", fieldType: "Text", currentValue: existingRecord?.owner, proposedValue: proposed.owner ?? ""),
            FieldDiff(field: "Due date", fieldType: "Date", currentValue: existingRecord?.dueDate, proposedValue: proposed.dueDate ?? ""),
            FieldDiff(field: "Decisions", fieldType: "Rich text", currentValue: existingRecord?.decisions, proposedValue: proposed.decisions ?? ""),
            FieldDiff(field: "Risks", fieldType: "Rich text", currentValue: existingRecord?.risks, proposedValue: proposed.risks ?? ""),
            FieldDiff(field: "Action items", fieldType: "Rich text", currentValue: existingRecord?.actionItems?.joined(separator: "; "), proposedValue: actionsList.joined(separator: "; ")),
            FieldDiff(field: "Source note", fieldType: "URL", currentValue: existingRecord?.sourceNote, proposedValue: proposed.sourceNote)
        ]

        return (proposed, diffs)
    }

    /// Canonical 5-step DAG plan for "Meeting note to project update".
    public static func makeMeetingNoteToProjectUpdatePlan(sourceRef: String) -> [PlanStep] {
        [
            PlanStep(
                stepID: "step_1_read_note",
                tool: "notes.read_note",
                purpose: "Read selected meeting note (\(sourceRef))",
                dependsOn: [],
                inputs: [sourceRef],
                outputs: ["note_text"],
                preconditions: ["context_consent_granted"],
                riskLevel: .read,
                approvalRequired: false,
                onFailure: .askUser,
                status: .ready
            ),
            PlanStep(
                stepID: "step_2_extract_facts",
                tool: "llm.extract_structured_data",
                purpose: "Extract decisions, owner, milestone, risks, and action items with source spans",
                dependsOn: ["step_1_read_note"],
                inputs: ["note_text"],
                outputs: ["structured_extraction"],
                preconditions: [],
                riskLevel: .read,
                approvalRequired: false,
                onFailure: .retry,
                status: .pending
            ),
            PlanStep(
                stepID: "step_3_describe_schema",
                tool: "database.describe_schema",
                purpose: "Inspect live Projects database schema before mapping",
                dependsOn: ["step_2_extract_facts"],
                inputs: ["Projects"],
                outputs: ["projects_schema"],
                preconditions: ["database_connector_ready"],
                riskLevel: .read,
                approvalRequired: false,
                onFailure: .askUser,
                status: .pending
            ),
            PlanStep(
                stepID: "step_4_draft_and_map",
                tool: "llm.map_fields",
                purpose: "Draft project update and map facts to validated Projects fields",
                dependsOn: ["step_2_extract_facts", "step_3_describe_schema"],
                inputs: ["structured_extraction", "projects_schema"],
                outputs: ["project_update_draft", "field_diff"],
                preconditions: ["schema_inspected"],
                riskLevel: .lowRiskWrite,
                approvalRequired: true,
                onFailure: .askUser,
                status: .pending
            ),
            PlanStep(
                stepID: "step_5_write_project",
                tool: "database.update_page_properties",
                purpose: "Write approved project update and follow-up actions to Projects database",
                dependsOn: ["step_4_draft_and_map"],
                inputs: ["field_diff"],
                outputs: ["updated_record", "rollback_snapshot"],
                preconditions: ["schema_inspected", "user_diff_approved"],
                riskLevel: .highRiskWrite,
                approvalRequired: true,
                onFailure: .abort,
                status: .pending
            )
        ]
    }
}
