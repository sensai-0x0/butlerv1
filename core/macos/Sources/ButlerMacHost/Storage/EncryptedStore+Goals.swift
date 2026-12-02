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
            try db.execute(sql: "DELETE FROM goal_documents WHERE goal_id = ?", arguments: [id])
            try db.execute(sql: "DELETE FROM goal_episodes WHERE goal_id = ?", arguments: [id])
            try db.execute(sql: "DELETE FROM goals WHERE id = ?", arguments: [id])
        }
    }

    public func deleteAllGoals() async throws {
        try await dbPool.write { db in
            try db.execute(sql: "DELETE FROM goal_documents")
            try db.execute(sql: "DELETE FROM goal_episodes")
            try db.execute(sql: "DELETE FROM goals")
        }
    }

    public func listDocuments(goalID: String) async throws -> [String: GoalDocument] {
        let blobs: [Data] = try await dbPool.read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM goal_documents WHERE goal_id = ?", arguments: [goalID])
        }
        let documents = decodeRows(blobs, as: GoalDocument.self, table: "goal_documents")
            .compactMap(GoalDocumentCodec.validated)
            .filter { $0.goalID == goalID }
        return Dictionary(documents.map { ($0.specID, $0) }, uniquingKeysWith: { first, _ in first })
    }

    public func saveDocument(_ document: GoalDocument) async throws {
        guard GoalDocumentCodec.validated(document) != nil else { throw GoalStorageError.invalidDocument }
        let blob = try seal(document)
        try await dbPool.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO goal_documents (goal_id, spec_id, payload) VALUES (?, ?, ?)",
                arguments: [document.goalID, document.specID, blob]
            )
        }
    }

    public func listEpisodes() async throws -> [GoalEpisode] {
        let blobs: [Data] = try await dbPool.read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM goal_episodes ORDER BY completed_at_ms DESC, goal_id DESC")
        }
        return decodeRows(blobs, as: GoalEpisode.self, table: "goal_episodes")
    }

    public func saveEpisode(_ episode: GoalEpisode) async throws {
        let blob = try seal(episode)
        try await dbPool.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO goal_episodes (goal_id, completed_at_ms, payload) VALUES (?, ?, ?)",
                arguments: [episode.goalID, episode.completedAtMs, blob]
            )
        }
    }

    public func deleteAllEpisodes() async throws {
        try await dbPool.write { db in try db.execute(sql: "DELETE FROM goal_episodes") }
    }
}
