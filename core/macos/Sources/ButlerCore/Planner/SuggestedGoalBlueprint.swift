import Foundation

/// A model-proposed guided goal (P6.1, `shared/schemas/runtime/SuggestedGoalBlueprint.schema.json`).
/// It is only a proposal: it compiles to `PlanStep`s that `WorkflowPlanner` validates and orders,
/// the person approves it, and only the person marks steps complete.
public struct SuggestedGoalBlueprint: Sendable, Codable, Equatable {
    public struct Step: Sendable, Codable, Equatable, Identifiable {
        public enum Kind: String, Sendable, Codable { case manual, assisted }
        public let id: String
        public let title: String
        public let detail: String?
        public let kind: Kind
        public let dependsOn: [String]

        public init(id: String, title: String, detail: String? = nil, kind: Kind, dependsOn: [String] = []) {
            self.id = id
            self.title = title
            self.detail = detail
            self.kind = kind
            self.dependsOn = dependsOn
        }
    }

    public let title: String
    public let objective: String
    public let steps: [Step]

    public init(title: String, objective: String, steps: [Step]) {
        self.title = title
        self.objective = objective
        self.steps = steps
    }

    public enum BlueprintError: Error, Equatable, Sendable {
        case invalid(String)
    }

    /// Manual steps are tracked only; assisted steps can have Butler draft text for them.
    public static func tool(for kind: Step.Kind) -> String {
        kind == .manual ? "goals.manual_step" : "llm.draft_document"
    }

    /// Field-level checks the JSON Schema also states, enforced again on the Swift side.
    public func validate() throws {
        guard (1...120).contains(title.count) else { throw BlueprintError.invalid("title length") }
        guard (1...1000).contains(objective.count) else { throw BlueprintError.invalid("objective length") }
        guard (1...20).contains(steps.count) else { throw BlueprintError.invalid("step count") }
        let idChars = Set("abcdefghijklmnopqrstuvwxyz0123456789_-")
        for step in steps {
            guard let first = step.id.first, first.isLetter, first.isLowercase, step.id.count <= 32,
                  step.id.allSatisfy({ idChars.contains($0) }) else { throw BlueprintError.invalid("step id") }
            guard (1...160).contains(step.title.count), (step.detail?.count ?? 0) <= 1000 else {
                throw BlueprintError.invalid("step text length")
            }
        }
    }

    /// Validates and compiles to an ordered, acyclic plan (reuses `WorkflowPlanner`, never forks it).
    public func compile(registry: ToolRegistry) throws -> [PlanStep] {
        try validate()
        let steps = self.steps.map { step in
            let tool = Self.tool(for: step.kind)
            return PlanStep(
                stepID: step.id,
                tool: tool,
                purpose: step.title,
                dependsOn: step.dependsOn,
                riskLevel: registry.metadata(for: tool)?.riskLevel ?? .read,
                approvalRequired: step.kind == .assisted,
                onFailure: .askUser,
                status: .pending
            )
        }
        return try WorkflowPlanner.validateDAG(steps, registry: registry)
    }
}
