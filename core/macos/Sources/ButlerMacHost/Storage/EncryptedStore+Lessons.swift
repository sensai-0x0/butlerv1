import ButlerCore
import ButlerIntelligenceHost
import Foundation
import GRDB

/// A lesson the person approved (ADR-0021): sealed, deduplicated by normalised text, retrievable as semantic
/// memory. Only approval creates one; a model proposal alone never reaches this table.
public struct LessonRecord: Sendable, Codable, Equatable, Identifiable {
    public enum Origin: String, Sendable, Codable { case proposed, edited }

    public let id: String
    public let kind: RuntimeLessonKind
    public let text: String
    public let sourceRefs: [String]
    public let origin: Origin
    public let createdAtMs: Int64

    public init(id: String, kind: RuntimeLessonKind, text: String, sourceRefs: [String], origin: Origin,
                createdAtMs: Int64) {
        self.id = id
        self.kind = kind
        self.text = text
        self.sourceRefs = sourceRefs
        self.origin = origin
        self.createdAtMs = createdAtMs
    }

    /// Case- and whitespace-insensitive form used for deduplication.
    public static func normalized(_ text: String) -> String {
        text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

public enum LessonStoreError: Error, Equatable {
    case duplicate
}

extension EncryptedStore {
    /// Keyed (HMAC) blind index of the normalised text: equality without exposing the text.
    func lessonKey(_ text: String) -> String {
        Self.computeBlindIndex(LessonRecord.normalized(text), key: blindIndexKey)
    }

    public func saveLesson(_ lesson: LessonRecord) async throws {
        let blob = try seal(lesson)
        let key = lessonKey(lesson.text)
        let (id, createdAtMs) = (lesson.id, lesson.createdAtMs)
        try await dbPool.write { db in
            if try Bool.fetchOne(db, sql: "SELECT 1 FROM lessons WHERE normalized_hash = ?", arguments: [key]) == true {
                throw LessonStoreError.duplicate
            }
            try db.execute(sql: "INSERT INTO lessons (id, normalized_hash, created_at_ms, payload) VALUES (?, ?, ?, ?)",
                           arguments: [id, key, createdAtMs, blob])
        }
    }

    public func hasLesson(text: String) async throws -> Bool {
        let key = lessonKey(text)
        return try await dbPool.read { db in
            try Bool.fetchOne(db, sql: "SELECT 1 FROM lessons WHERE normalized_hash = ?", arguments: [key]) == true
        }
    }

    public func listLessons(limit: Int = 200) async throws -> [LessonRecord] {
        let blobs: [Data] = try await dbPool.read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM lessons ORDER BY created_at_ms DESC LIMIT ?", arguments: [limit])
        }
        return decodeRows(blobs, as: LessonRecord.self, table: "lessons")
    }

    public func deleteLesson(id: String) async throws {
        try await dbPool.write { db in try db.execute(sql: "DELETE FROM lessons WHERE id = ?", arguments: [id]) }
    }
}
