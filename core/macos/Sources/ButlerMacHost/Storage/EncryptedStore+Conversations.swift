import ButlerCore
import Foundation
import GRDB

/// Sealed metadata for one conversation (P4.4). Carries no content: the title and turns exist
/// only for conversations the person explicitly saved (D3: ephemeral by default).
public struct ConversationRecord: Sendable, Codable, Equatable, Identifiable {
    public let id: String
    public var createdAtMs: Int64
    public var updatedAtMs: Int64
    public var saved: Bool
    public var title: String?
    public var turnCount: Int
    public var inputTokens: Int
    public var outputTokens: Int
    public var models: [String]

    public init(id: String, createdAtMs: Int64, updatedAtMs: Int64, saved: Bool = false, title: String? = nil,
                turnCount: Int = 0, inputTokens: Int = 0, outputTokens: Int = 0, models: [String] = []) {
        self.id = id
        self.createdAtMs = createdAtMs
        self.updatedAtMs = updatedAtMs
        self.saved = saved
        self.title = title
        self.turnCount = turnCount
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.models = models
    }
}

public struct ConversationTurnRecord: Sendable, Codable, Equatable, Identifiable {
    public enum Role: String, Sendable, Codable { case user, assistant }
    public let id: String
    public let conversationID: String
    public let atMs: Int64
    public let role: Role
    public let text: String
    public let model: String?

    public init(id: String, conversationID: String, atMs: Int64, role: Role, text: String, model: String? = nil) {
        self.id = id
        self.conversationID = conversationID
        self.atMs = atMs
        self.role = role
        self.text = text
        self.model = model
    }
}

extension EncryptedStore {
    /// Upserts metadata. A record that is not saved never carries a title.
    public func saveConversation(_ record: ConversationRecord) async throws {
        var stored = record
        if !stored.saved { stored.title = nil }
        let blob = try seal(stored)
        let (id, updatedAtMs) = (stored.id, stored.updatedAtMs)
        try await dbPool.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO conversations (id, updated_at_ms, payload) VALUES (?, ?, ?)",
                arguments: [id, updatedAtMs, blob]
            )
        }
    }

    public func listConversations(limit: Int = 100) async throws -> [ConversationRecord] {
        let blobs: [Data] = try await dbPool.read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM conversations ORDER BY updated_at_ms DESC LIMIT ?",
                              arguments: [limit])
        }
        return decodeRows(blobs, as: ConversationRecord.self, table: "conversations")
    }

    /// Replaces a saved conversation's turns. Refuses to write turns for an unsaved conversation.
    public func replaceConversationTurns(_ turns: [ConversationTurnRecord], for conversation: ConversationRecord) async throws {
        guard conversation.saved else { throw ConversationStoreError.notSaved }
        let rows = try turns.filter { $0.conversationID == conversation.id }.map { ($0, try seal($0)) }
        try await dbPool.write { db in
            try db.execute(sql: "DELETE FROM conversation_turns WHERE conversation_id = ?", arguments: [conversation.id])
            for (turn, blob) in rows {
                try db.execute(
                    sql: "INSERT INTO conversation_turns (id, conversation_id, at_ms, payload) VALUES (?, ?, ?, ?)",
                    arguments: [turn.id, turn.conversationID, turn.atMs, blob]
                )
            }
        }
    }

    public func listConversationTurns(conversationID: String) async throws -> [ConversationTurnRecord] {
        let blobs: [Data] = try await dbPool.read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM conversation_turns WHERE conversation_id = ? ORDER BY at_ms ASC",
                              arguments: [conversationID])
        }
        return decodeRows(blobs, as: ConversationTurnRecord.self, table: "conversation_turns")
    }

    /// Forget one conversation: metadata and any saved turns.
    public func forgetConversation(id: String) async throws {
        try await dbPool.write { db in
            try db.execute(sql: "DELETE FROM conversation_turns WHERE conversation_id = ?", arguments: [id])
            try db.execute(sql: "DELETE FROM conversations WHERE id = ?", arguments: [id])
        }
    }

    /// Forget everything conversational.
    public func forgetAllConversations() async throws {
        try await dbPool.write { db in
            try db.execute(sql: "DELETE FROM conversation_turns")
            try db.execute(sql: "DELETE FROM conversations")
        }
    }
}

public enum ConversationStoreError: Error, Equatable, Sendable {
    case notSaved
}
