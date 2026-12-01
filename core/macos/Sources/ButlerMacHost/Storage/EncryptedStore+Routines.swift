import ButlerCore
import Foundation
import GRDB

/// Routines and applied-change history, sealed like every other table (task-uiux 6.3).
extension EncryptedStore: WorkflowDraftSink {
    /// `INSERT OR REPLACE` keyed by draftId, so a resent draft never duplicates.
    public func saveWorkflowDraft(_ draft: WorkflowDraft) async throws {
        let blob = try seal(draft)
        try await dbPool.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO workflow_drafts (id, created_at_ms, payload) VALUES (?, ?, ?)",
                arguments: [draft.draftId, draft.createdAtMs, blob]
            )
        }
    }
}

extension EncryptedStore {
    public func saveRoutine(_ routine: Routine, updatedAt: String) async throws {
        let blob = try seal(routine)
        try await dbPool.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO routines (id, updated_at, payload) VALUES (?, ?, ?)",
                arguments: [routine.id, updatedAt, blob]
            )
        }
    }

    public func listRoutines() async throws -> [Routine] {
        let blobs: [Data] = try await dbPool.read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM routines ORDER BY updated_at DESC")
        }
        return decodeRows(blobs, as: Routine.self, table: "routines")
    }

    public func deleteRoutine(id: String) async throws {
        try await dbPool.write { db in
            try db.execute(sql: "DELETE FROM routines WHERE id = ?", arguments: [id])
        }
    }

    public func appendHistory(_ entry: HistoryEntry) async throws {
        let blob = try seal(entry)
        try await dbPool.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO history_entries (id, at_ms, payload) VALUES (?, ?, ?)",
                arguments: [entry.id, entry.atMs, blob]
            )
        }
    }

    public func listHistory(limit: Int = 200) async throws -> [HistoryEntry] {
        let blobs: [Data] = try await dbPool.read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM history_entries ORDER BY at_ms DESC LIMIT ?", arguments: [limit])
        }
        return decodeRows(blobs, as: HistoryEntry.self, table: "history_entries")
    }

    // MARK: Workflow drafts from Chrome

    public func listWorkflowDrafts() async throws -> [WorkflowDraft] {
        let blobs: [Data] = try await dbPool.read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM workflow_drafts ORDER BY created_at_ms DESC")
        }
        return decodeRows(blobs, as: WorkflowDraft.self, table: "workflow_drafts")
    }

    public func deleteWorkflowDraft(id: String) async throws {
        try await dbPool.write { db in
            try db.execute(sql: "DELETE FROM workflow_drafts WHERE id = ?", arguments: [id])
        }
    }

    /// Enforces the retention window; `nil` cutoff deletes everything (session-only or Clear).
    public func pruneHistory(olderThanMs cutoff: Int64?) async throws {
        try await dbPool.write { db in
            if let cutoff {
                try db.execute(sql: "DELETE FROM history_entries WHERE at_ms < ?", arguments: [cutoff])
            } else {
                try db.execute(sql: "DELETE FROM history_entries")
            }
        }
    }
}
