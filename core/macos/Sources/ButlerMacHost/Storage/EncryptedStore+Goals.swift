import ButlerCore
import Foundation
import GRDB

/// Guided Goals persistence (guided-goals G2.4, ADR-0010). Payloads are sealed; rows that fail to
/// open or fall outside the GoalInstance schema are skipped, never half-loaded.
extension EncryptedStore: GoalRepository {
    public func listGoals() async throws -> [GoalInstance] {
        let blobs: [Data] = try await dbPool.read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM goals ORDER BY updated_at_ms DESC, id DESC")
        }
        return decodeRows(blobs, as: GoalInstance.self, table: "goals").compactMap(GoalInstanceCodec.validated)
    }

    public func loadGoal(id: String) async throws -> GoalInstance? {
        let blob: Data? = try await dbPool.read { db in
            try Data.fetchOne(db, sql: "SELECT payload FROM goals WHERE id = ?", arguments: [id])
        }
        guard let blob else { return nil }
        return decodeRows([blob], as: GoalInstance.self, table: "goals").first.flatMap(GoalInstanceCodec.validated)
    }

    public func saveGoal(_ goal: GoalInstance) async throws {
        guard GoalInstanceCodec.validated(goal) != nil else { throw StoreError.invalidEnvelope }
        let blob = try seal(goal)
        try await dbPool.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO goals (id, updated_at_ms, payload) VALUES (?, ?, ?)",
                arguments: [goal.id, goal.updatedAtMs, blob]
            )
        }
    }

    public func deleteGoal(id: String) async throws {
        try await dbPool.write { db in
            try db.execute(sql: "DELETE FROM goals WHERE id = ?", arguments: [id])
        }
    }

    public func deleteAllGoals() async throws {
        try await dbPool.write { db in
            try db.execute(sql: "DELETE FROM goals")
        }
    }
}
