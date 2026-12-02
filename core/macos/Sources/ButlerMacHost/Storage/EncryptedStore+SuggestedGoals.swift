import ButlerCore
import Foundation
import GRDB

/// An approved guided goal (P6.2). Created only when the person approves a blueprint; its step
/// statuses change only through the person's own actions, never from a model.
public struct SuggestedGoalRecord: Sendable, Codable, Equatable, Identifiable {
    public struct StepState: Sendable, Codable, Equatable, Identifiable {
        public let id: String
        public let title: String
        public let detail: String?
        public let kind: SuggestedGoalBlueprint.Step.Kind
        public let dependsOn: [String]
        public var status: PlanStepStatus
    }

    public let id: String
    public let title: String
    public let objective: String
    public let origin: String  // "model" (approved proposal) or "person"
    public var steps: [StepState]  // in WorkflowPlanner order
    public let createdAtMs: Int64
    public var updatedAtMs: Int64

    /// Compiles through `SuggestedGoalBlueprint.compile` so the stored order is the planner's topological order.
    public static func approved(_ blueprint: SuggestedGoalBlueprint, id: String, origin: String, registry: ToolRegistry,
                                nowMs: Int64) throws -> SuggestedGoalRecord {
        let ordered = try blueprint.compile(registry: registry)
        let byID = Dictionary(uniqueKeysWithValues: blueprint.steps.map { ($0.id, $0) })
        let steps = ordered.compactMap { planned -> StepState? in
            guard let step = byID[planned.stepID] else { return nil }
            return StepState(id: step.id, title: step.title, detail: step.detail, kind: step.kind,
                             dependsOn: step.dependsOn, status: .pending)
        }
        return SuggestedGoalRecord(id: id, title: blueprint.title, objective: blueprint.objective, origin: origin,
                          steps: steps, createdAtMs: nowMs, updatedAtMs: nowMs)
    }

    /// A step is ready when every dependency is complete.
    public func isReady(_ step: StepState) -> Bool {
        let done = Set(steps.filter { $0.status == .completed }.map(\.id))
        return step.status != .completed && step.dependsOn.allSatisfy(done.contains)
    }

    /// Person-only transition. Completing a step that is not ready is refused.
    public func settingStep(_ stepID: String, done: Bool, nowMs: Int64) -> SuggestedGoalRecord? {
        guard let index = steps.firstIndex(where: { $0.id == stepID }) else { return nil }
        if done && !isReady(steps[index]) { return nil }
        if !done, steps.contains(where: { $0.status == .completed && $0.dependsOn.contains(stepID) }) { return nil }
        var copy = self
        copy.steps[index].status = done ? .completed : .pending
        copy.updatedAtMs = nowMs
        return copy
    }

    public var isComplete: Bool { steps.allSatisfy { $0.status == .completed } }
}

extension EncryptedStore {
    public func saveSuggestedGoal(_ goal: SuggestedGoalRecord) async throws {
        let blob = try seal(goal)
        let (id, updatedAtMs) = (goal.id, goal.updatedAtMs)
        try await dbPool.write { db in
            try db.execute(sql: "INSERT OR REPLACE INTO suggested_goals (id, updated_at_ms, payload) VALUES (?, ?, ?)",
                           arguments: [id, updatedAtMs, blob])
        }
    }

    public func listSuggestedGoals(limit: Int = 100) async throws -> [SuggestedGoalRecord] {
        let blobs: [Data] = try await dbPool.read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM suggested_goals ORDER BY updated_at_ms DESC LIMIT ?", arguments: [limit])
        }
        return decodeRows(blobs, as: SuggestedGoalRecord.self, table: "suggested_goals")
    }

    public func deleteSuggestedGoal(id: String) async throws {
        try await dbPool.write { db in
            try db.execute(sql: "DELETE FROM suggested_goals WHERE id = ?", arguments: [id])
        }
    }
}
