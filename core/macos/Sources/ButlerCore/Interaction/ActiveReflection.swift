import Foundation

/// Editable, user-authored workflow state. Imported browser steps remain references until
/// the user explicitly maps them to an allow-listed tool or marks them reference-only.
public struct ActiveReflectionStepDraft: Equatable, Identifiable, Sendable {
    public var id: String
    public var tool: String
    public var purpose: String
    public var dependencies: String
    public var inputs: String
    public var outputs: String
    public var preconditions: String
    public var referenceOnly: Bool
    public var sourceSummary: String?

    public init(
        id: String = "step_1",
        tool: String = "",
        purpose: String = "",
        dependencies: String = "",
        inputs: String = "",
        outputs: String = "",
        preconditions: String = "",
        referenceOnly: Bool = false,
        sourceSummary: String? = nil
    ) {
        self.id = id
        self.tool = tool
        self.purpose = purpose
        self.dependencies = dependencies
        self.inputs = inputs
        self.outputs = outputs
        self.preconditions = preconditions
        self.referenceOnly = referenceOnly
        self.sourceSummary = sourceSummary
    }
}

public struct ActiveReflectionDraft: Equatable, Sendable {
    public var workflowID: String?
    public var name: String
    public var trigger: String
    public var steps: [ActiveReflectionStepDraft]

    public init(
        workflowID: String? = nil,
        name: String = "",
        trigger: String = "manual",
        steps: [ActiveReflectionStepDraft] = [ActiveReflectionStepDraft()]
    ) {
        self.workflowID = workflowID
        self.name = name
        self.trigger = trigger
        self.steps = steps
    }

    public static func importing(_ recording: WorkflowDraft) -> ActiveReflectionDraft {
        ActiveReflectionDraft(
            name: String(recording.name.prefix(60)),
            steps: recording.steps.enumerated().map { index, step in
                ActiveReflectionStepDraft(
                    id: "step_\(index + 1)",
                    purpose: "Map imported \(step.kind.rawValue) step",
                    sourceSummary: [step.kind.rawValue, step.site, step.path, step.target]
                        .compactMap { $0 }
                        .joined(separator: " · ")
                )
            }
        )
    }
}

public enum ActiveReflectionError: Error, Equatable, LocalizedError, Sendable {
    case invalidName
    case invalidTrigger
    case noExecutableSteps
    case emptyStepID(String)
    case unmappedImportedStep(String)
    case missingTool(String)
    case missingPurpose(String)
    case safetyMetadataMismatch(String)

    public var errorDescription: String? {
        switch self {
        case .invalidName: "Enter a workflow name between 1 and 60 characters."
        case .invalidTrigger: "Active Reflection supports manual and user_intent triggers."
        case .noExecutableSteps: "Add at least one executable tool step."
        case let .emptyStepID(id): "Step '\(id)' needs a non-empty step ID."
        case let .unmappedImportedStep(id): "Map '\(id)' to a tool, mark it reference-only, or remove it."
        case let .missingTool(id): "Choose an allow-listed tool for '\(id)'."
        case let .missingPurpose(id): "Explain the purpose of '\(id)'."
        case let .safetyMetadataMismatch(id): "Safety metadata for '\(id)' must come from the ToolRegistry."
        }
    }
}

public enum ActiveReflectionBuilder {
    public static func workflow(
        from draft: ActiveReflectionDraft,
        workflowID: String,
        version: Int,
        registry: ToolRegistry
    ) throws -> Workflow {
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 60 else { throw ActiveReflectionError.invalidName }
        guard draft.trigger == "manual" || draft.trigger == "user_intent" else {
            throw ActiveReflectionError.invalidTrigger
        }

        var steps: [PlanStep] = []
        var permissions = Set<String>()
        for editable in draft.steps where !editable.referenceOnly {
            let stepID = editable.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !stepID.isEmpty else { throw ActiveReflectionError.emptyStepID(editable.id) }
            guard editable.sourceSummary == nil || !editable.tool.isEmpty else {
                throw ActiveReflectionError.unmappedImportedStep(stepID)
            }
            guard !editable.tool.isEmpty, let metadata = registry.metadata(for: editable.tool) else {
                throw ActiveReflectionError.missingTool(stepID)
            }
            let purpose = editable.purpose.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !purpose.isEmpty else { throw ActiveReflectionError.missingPurpose(stepID) }
            permissions.formUnion(metadata.requiredPermissions)
            steps.append(PlanStep(
                stepID: stepID,
                tool: metadata.name,
                purpose: purpose,
                dependsOn: list(editable.dependencies),
                inputs: list(editable.inputs),
                outputs: list(editable.outputs),
                preconditions: list(editable.preconditions),
                riskLevel: metadata.riskLevel,
                approvalRequired: metadata.riskLevel != .read,
                retryPolicy: metadata.retryPolicy,
                onFailure: .askUser,
                status: .ready
            ))
        }
        guard !steps.isEmpty else { throw ActiveReflectionError.noExecutableSteps }
        let ordered = try WorkflowPlanner.validateDAG(steps, registry: registry)
        for step in ordered {
            guard let metadata = registry.metadata(for: step.tool),
                  step.riskLevel == metadata.riskLevel,
                  step.approvalRequired == (metadata.riskLevel != .read) else {
                throw ActiveReflectionError.safetyMetadataMismatch(step.stepID)
            }
        }
        return Workflow(
            workflowID: workflowID,
            name: name,
            trigger: draft.trigger,
            steps: ordered,
            inputSchema: ["type": .string("object")],
            outputSchema: ["type": .string("object")],
            requiredPermissions: permissions.sorted(),
            confidence: 1.0,
            usageCount: 0,
            createdFrom: .userSaved,
            version: max(1, version)
        )
    }

    public static func draft(from workflow: Workflow) -> ActiveReflectionDraft {
        ActiveReflectionDraft(
            workflowID: workflow.workflowID,
            name: workflow.name,
            trigger: workflow.trigger == "user_intent" ? "user_intent" : "manual",
            steps: workflow.steps.map { step in
                ActiveReflectionStepDraft(
                    id: step.stepID,
                    tool: step.tool,
                    purpose: step.purpose,
                    dependencies: step.dependsOn.joined(separator: ", "),
                    inputs: step.inputs.joined(separator: ", "),
                    outputs: step.outputs.joined(separator: ", "),
                    preconditions: step.preconditions.joined(separator: ", ")
                )
            }
        )
    }

    private static func list(_ value: String) -> [String] {
        value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}
