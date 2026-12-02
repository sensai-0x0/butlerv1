import Foundation

/// The document relationship engine (spec §8, guided-goals G5.3): which documents a change may
/// affect. Answers and documents are nodes; edges come from task inputs and stage dependencies.
public enum DocumentImpact {
    public enum Change: Equatable, Sendable {
        case answer(String)
        case stage(String)
        case document(String)
    }

    /// Documents in the plan that may need updating after `change`, in blueprint document order.
    /// Never includes documents of the changed stage itself (those are being edited).
    public static func affectedDocuments(
        by change: Change, plan: GoalPlan?, blueprint: GoalBlueprint
    ) -> [String] {
        guard let graph = try? StageGraph(blueprint.stages) else { return [] }
        let included = Set(plan?.included ?? blueprint.stages.map(\.id))
        let roots: [String]
        var touched: [String] = []
        switch change {
        case let .answer(questionID):
            roots = blueprint.stages.filter { stage in
                stage.tasks.contains { $0.inputs.contains(.answer(questionID)) }
            }.map(\.id)
            touched = roots
        case let .stage(stageID):
            roots = [stageID]
        case let .document(documentID):
            roots = blueprint.producer(of: documentID).map { [$0.id] } ?? []
        }
        let stages = Set(touched + roots.flatMap(graph.descendants(of:))).intersection(included)
        let outputs = Set(blueprint.stages.filter { stages.contains($0.id) }.flatMap(\.outputs))
        return blueprint.documents.map(\.id).filter(outputs.contains)
    }

    /// Plain-language preview: "Changing Pricing may affect: Service portfolio, Financial model".
    public static func preview(
        of change: Change, plan: GoalPlan?, blueprint: GoalBlueprint
    ) -> String? {
        let names = affectedDocuments(by: change, plan: plan, blueprint: blueprint)
            .compactMap { blueprint.document($0)?.name }
        guard !names.isEmpty else { return nil }
        let subject: String
        switch change {
        case let .answer(id): subject = blueprint.question(id)?.prompt ?? id
        case let .stage(id): subject = blueprint.stage(id)?.name ?? id
        case let .document(id): subject = blueprint.document(id)?.name ?? id
        }
        return "Changing \(subject) may affect: \(names.joined(separator: ", "))"
    }
}
