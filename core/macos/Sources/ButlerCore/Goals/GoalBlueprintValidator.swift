import Foundation

/// Semantic rules for a decoded blueprint. Mirrors `shared/blueprints/blueprint_rules.py`; both run
/// over `shared/schemas/fixtures/goal-blueprint/invalid-semantic`. Returns messages; empty means valid.
public enum GoalBlueprintValidator {
    public static func semanticErrors(_ bp: GoalBlueprint) -> [String] {
        var errors = uniqueIDErrors(bp) + questionErrors(bp) + dependencyErrors(bp)
        let graph: StageGraph
        do {
            graph = try StageGraph(bp.stages)
        } catch StageGraph.GraphError.cycle(let path) {
            return errors + ["stage dependency cycle: " + path.joined(separator: " -> ")]
        } catch {
            return errors // duplicate or unknown ids, already reported
        }
        errors += outputErrors(bp)
        errors += inputErrors(bp, graph: graph)
        errors += conditionErrors(bp)
        return errors
    }

    private static func duplicates(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        var dupes: [String] = []
        for id in ids where !seen.insert(id).inserted && !dupes.contains(id) { dupes.append(id) }
        return dupes
    }

    private static func uniqueIDErrors(_ bp: GoalBlueprint) -> [String] {
        let groups: [(String, [String])] = [
            ("question", bp.discovery.map(\.id)),
            ("document", bp.documents.map(\.id)),
            ("stage", bp.stages.map(\.id)),
            ("task", bp.stages.flatMap { $0.tasks.map(\.id) })
        ]
        var errors = groups.flatMap { label, ids in duplicates(ids).map { "duplicate \(label) id '\($0)'" } }
        for doc in bp.documents {
            errors += duplicates(doc.sections.map(\.id)).map { "duplicate section id '\($0)' in document '\(doc.id)'" }
        }
        return errors
    }

    private static func questionErrors(_ bp: GoalBlueprint) -> [String] {
        bp.discovery.compactMap { q in
            if q.kind == .choice && q.choices == nil { return "choice question '\(q.id)' has no choices" }
            if q.kind != .choice && q.choices != nil {
                return "question '\(q.id)' has choices but is not a choice question"
            }
            return nil
        }
    }

    private static func dependencyErrors(_ bp: GoalBlueprint) -> [String] {
        let ids = Set(bp.stages.map(\.id))
        return bp.stages.flatMap { stage in
            stage.dependsOn.compactMap { dep in
                if dep == stage.id { return "stage '\(stage.id)' depends on itself" }
                return ids.contains(dep) ? nil : "stage '\(stage.id)' depends on unknown stage '\(dep)'"
            }
        }
    }

    private static func producers(_ bp: GoalBlueprint) -> [(String, [String])] {
        var order: [String] = []
        var map: [String: [String]] = [:]
        for id in bp.documents.map(\.id) where map[id] == nil {
            order.append(id)
            map[id] = []
        }
        for stage in bp.stages {
            for out in stage.outputs {
                if map[out] == nil { order.append(out) }
                map[out, default: []].append(stage.id)
            }
        }
        return order.map { ($0, map[$0] ?? []) }
    }

    private static func outputErrors(_ bp: GoalBlueprint) -> [String] {
        let declared = Set(bp.documents.map(\.id))
        return producers(bp).flatMap { doc, stages -> [String] in
            if !declared.contains(doc) { return stages.map { "stage '\($0)' outputs undeclared document '\(doc)'" } }
            if stages.isEmpty { return ["document '\(doc)' is never produced"] }
            if stages.count > 1 {
                return ["document '\(doc)' is produced by more than one stage: \(stages.joined(separator: ", "))"]
            }
            return []
        }
    }

    private static func inputErrors(_ bp: GoalBlueprint, graph: StageGraph) -> [String] {
        let questions = Set(bp.discovery.map(\.id))
        let made = Dictionary(producers(bp), uniquingKeysWith: { first, _ in first })
        var errors: [String] = []
        for stage in bp.stages {
            let upstream = Set(graph.ancestors(of: stage.id))
            for task in stage.tasks {
                for input in task.inputs {
                    switch input {
                    case let .answer(id) where !questions.contains(id):
                        errors.append("task '\(task.id)' reads unknown answer '\(id)'")
                    case let .document(id) where !(made[id] ?? []).contains(where: upstream.contains):
                        errors.append("task '\(task.id)' reads document '\(id)' that no upstream stage produces")
                    default:
                        break
                    }
                }
            }
        }
        return errors
    }

    private static func conditionErrors(_ bp: GoalBlueprint) -> [String] {
        bp.stages.flatMap { stage -> [String] in
            guard let cond = stage.when else { return [] }
            guard let q = bp.question(cond.answer) else {
                return ["stage '\(stage.id)' condition reads unknown answer '\(cond.answer)'"]
            }
            guard q.kind == .choice else {
                return ["stage '\(stage.id)' condition reads '\(q.id)', which is not a choice question"]
            }
            return cond.values.filter { !(q.choices ?? []).contains($0) }.map {
                "stage '\(stage.id)' condition value '\($0)' is not a choice of '\(q.id)'"
            }
        }
    }
}
