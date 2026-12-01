import ButlerCore
import CryptoKit
import Foundation
import GRDB

/// Serialized Swift actor storing Butler workflow state in SQLite (`GRDB`) with
/// AES-256-GCM envelope encryption (`CryptoKit`) inside a `0700` local directory.
public actor EncryptedStore: StorePort {
    private let dbQueue: DatabaseQueue
    private let encryptionKey: SymmetricKey

    public init(directoryURL: URL? = nil, encryptionKey: SymmetricKey) throws {
        let baseDir: URL
        if let directoryURL {
            baseDir = directoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            baseDir = appSupport.appendingPathComponent("Butler", isDirectory: true)
        }

        try FileManager.default.createDirectory(
            at: baseDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        let dbURL = baseDir.appendingPathComponent("butler.sqlite")
        self.dbQueue = try DatabaseQueue(path: dbURL.path)
        self.encryptionKey = encryptionKey
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dbURL.path)

        try Self.migrate(dbQueue)
    }

    private static func migrate(_ dbQueue: DatabaseQueue) throws {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1_core_tables") { db in
            try db.create(table: "tasks", ifNotExists: true) { t in
                t.column("id", .text).primaryKey()
                t.column("status", .text).notNull()
                t.column("payload", .blob).notNull()
                t.column("updated_at", .text).notNull()
            }
            try db.create(table: "workflows", ifNotExists: true) { t in
                t.column("id", .text).primaryKey()
                t.column("created_from", .text).notNull()
                t.column("payload", .blob).notNull()
            }
            try db.create(table: "runs", ifNotExists: true) { t in
                t.column("id", .text).primaryKey()
                t.column("task_id", .text).notNull()
                t.column("started_at", .text).notNull()
                t.column("payload", .blob).notNull()
            }
            try db.create(table: "tool_calls", ifNotExists: true) { t in
                t.column("id", .text).primaryKey()
                t.column("idempotency_key", .text).notNull().indexed()
                t.column("started_at", .text).notNull()
                t.column("payload", .blob).notNull()
            }
            try db.create(table: "learning_signals", ifNotExists: true) { t in
                t.column("id", .text).primaryKey()
                t.column("payload", .blob).notNull()
            }
            try db.create(table: "audit_events", ifNotExists: true) { t in
                t.column("id", .text).primaryKey()
                t.column("timestamp", .text).notNull()
                t.column("payload", .blob).notNull()
            }
            try db.create(table: "projects_records", ifNotExists: true) { t in
                t.column("id", .text).primaryKey()
                t.column("project_name", .text).notNull()
                t.column("payload", .blob).notNull()
                t.column("last_updated", .text).notNull()
            }
            try db.create(table: "projects_snapshots", ifNotExists: true) { t in
                t.column("id", .text).primaryKey()
                t.column("record_id", .text).notNull()
                t.column("idempotency_key", .text).notNull()
                t.column("payload", .blob).notNull()
                t.column("created_at", .text).notNull()
            }
        }
        try migrator.migrate(dbQueue)
    }

    // MARK: - AES-256-GCM Seal / Open

    private func seal<T: Encodable>(_ value: T) throws -> Data {
        let raw = try JSONEncoder().encode(value)
        let sealed = try AES.GCM.seal(raw, using: encryptionKey)
        guard let combined = sealed.combined else {
            throw NSError(domain: "ButlerStore", code: 1)
        }
        return combined
    }

    private func open<T: Decodable>(_ data: Data, as type: T.Type) throws -> T {
        let box = try AES.GCM.SealedBox(combined: data)
        let plain = try AES.GCM.open(box, using: encryptionKey)
        return try JSONDecoder().decode(T.self, from: plain)
    }

    // MARK: - StorePort

    public func saveTask(_ task: TaskEnvelope) async throws {
        let blob = try seal(task)
        let now = ISO8601DateFormatter().string(from: Date())
        try await dbQueue.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO tasks (id, status, payload, updated_at) VALUES (?, ?, ?, ?)",
                arguments: [task.taskID, task.status.rawValue, blob, now]
            )
        }
    }

    public func loadTask(id: String) async throws -> TaskEnvelope? {
        let blob: Data? = try await dbQueue.read { db in
            try Data.fetchOne(db, sql: "SELECT payload FROM tasks WHERE id = ?", arguments: [id])
        }
        guard let blob else { return nil }
        return try open(blob, as: TaskEnvelope.self)
    }

    public func listTasks() async throws -> [TaskEnvelope] {
        let blobs: [Data] = try await dbQueue.read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM tasks ORDER BY updated_at DESC")
        }
        return try blobs.map { try open($0, as: TaskEnvelope.self) }
    }

    public func saveWorkflow(_ workflow: Workflow) async throws {
        let blob = try seal(workflow)
        try await dbQueue.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO workflows (id, created_from, payload) VALUES (?, ?, ?)",
                arguments: [workflow.workflowID, workflow.createdFrom.rawValue, blob]
            )
        }
    }

    public func listWorkflows() async throws -> [Workflow] {
        let blobs: [Data] = try await dbQueue.read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM workflows")
        }
        return try blobs.map { try open($0, as: Workflow.self) }
    }

    public func deleteWorkflow(id: String) async throws {
        try await dbQueue.write { db in
            try db.execute(sql: "DELETE FROM workflows WHERE id = ?", arguments: [id])
        }
    }

    public func saveRun(_ run: WorkflowRun) async throws {
        let blob = try seal(run)
        try await dbQueue.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO runs (id, task_id, started_at, payload) VALUES (?, ?, ?, ?)",
                arguments: [run.runID, run.taskID, run.startedAt, blob]
            )
        }
    }

    public func listRuns() async throws -> [WorkflowRun] {
        let blobs: [Data] = try await dbQueue.read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM runs ORDER BY started_at DESC")
        }
        return try blobs.map { try open($0, as: WorkflowRun.self) }
    }

    public func appendToolCall(_ call: ToolCall) async throws {
        let blob = try seal(call)
        try await dbQueue.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO tool_calls (id, idempotency_key, started_at, payload) VALUES (?, ?, ?, ?)",
                arguments: [call.callID, call.idempotencyKey, call.startedAt, blob]
            )
        }
    }

    public func findToolCall(idempotencyKey: String) async throws -> ToolCall? {
        let blobs: [Data] = try await dbQueue.read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM tool_calls WHERE idempotency_key = ? ORDER BY started_at DESC", arguments: [idempotencyKey])
        }
        for blob in blobs {
            let decoded = try open(blob, as: ToolCall.self)
            if decoded.result != nil {
                return decoded
            }
        }
        return nil
    }

    public func appendLearningSignal(_ signal: LearningSignal) async throws {
        let blob = try seal(signal)
        try await dbQueue.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO learning_signals (id, payload) VALUES (?, ?)",
                arguments: [signal.signalID, blob]
            )
        }
    }

    public func listLearningSignals() async throws -> [LearningSignal] {
        let blobs: [Data] = try await dbQueue.read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM learning_signals")
        }
        return try blobs.map { try open($0, as: LearningSignal.self) }
    }

    public func appendAuditEvent(_ event: AuditEvent) async throws {
        let blob = try seal(event)
        try await dbQueue.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO audit_events (id, timestamp, payload) VALUES (?, ?, ?)",
                arguments: [event.eventID, event.timestamp, blob]
            )
        }
    }

    public func listAuditEvents() async throws -> [AuditEvent] {
        let blobs: [Data] = try await dbQueue.read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM audit_events ORDER BY timestamp DESC")
        }
        return try blobs.map { try open($0, as: AuditEvent.self) }
    }

    public func purgeAllInferredHistory() async throws {
        try await dbQueue.write { db in
            try db.execute(sql: "DELETE FROM learning_signals")
            try db.execute(sql: "DELETE FROM workflows WHERE created_from = ?", arguments: [WorkflowOriginSource.inferred.rawValue])
        }
    }

    // MARK: - Projects Database Persistence (M2 Local SQLite Backend)

    public func saveProjectRecord(_ record: ProjectsRecord) async throws -> ProjectsRecord {
        var assigned = record
        let id = record.recordID ?? UUID().uuidString
        assigned.recordID = id
        let projectName = assigned.project
        let lastUpdated = assigned.lastUpdated
        let blob = try seal(assigned)
        try await dbQueue.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO projects_records (id, project_name, payload, last_updated) VALUES (?, ?, ?, ?)",
                arguments: [id, projectName, blob, lastUpdated]
            )
        }
        return assigned
    }

    public func loadProjectRecord(id: String) async throws -> ProjectsRecord? {
        let blob: Data? = try await dbQueue.read { db in
            try Data.fetchOne(db, sql: "SELECT payload FROM projects_records WHERE id = ?", arguments: [id])
        }
        guard let blob else { return nil }
        return try open(blob, as: ProjectsRecord.self)
    }

    public func listProjectRecords() async throws -> [ProjectsRecord] {
        let blobs: [Data] = try await dbQueue.read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM projects_records ORDER BY last_updated DESC")
        }
        return try blobs.map { try open($0, as: ProjectsRecord.self) }
    }

    public func saveRollbackSnapshot(_ snapshot: ProjectsRecord, idempotencyKey: String) async throws {
        let blob = try seal(snapshot)
        let now = ISO8601DateFormatter().string(from: Date())
        try await dbQueue.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO projects_snapshots (id, record_id, idempotency_key, payload, created_at) VALUES (?, ?, ?, ?, ?)",
                arguments: [UUID().uuidString, snapshot.recordID ?? snapshot.project, idempotencyKey, blob, now]
            )
        }
    }

    public func loadLatestRollbackSnapshot(recordID: String) async throws -> (snapshotID: String, record: ProjectsRecord)? {
        let row: (String, Data)? = try await dbQueue.read { db in
            if let r = try Row.fetchOne(
                db,
                sql: "SELECT id, payload FROM projects_snapshots WHERE record_id = ? ORDER BY created_at DESC LIMIT 1",
                arguments: [recordID]
            ) {
                return (r["id"], r["payload"])
            }
            return nil
        }
        guard let row else { return nil }
        return (row.0, try open(row.1, as: ProjectsRecord.self))
    }

    public func restoreLatestRollbackSnapshot(recordID: String) async throws -> ProjectsRecord? {
        guard let latest = try await loadLatestRollbackSnapshot(recordID: recordID) else {
            return nil
        }
        let restored = try await saveProjectRecord(latest.record)
        try await dbQueue.write { db in
            try db.execute(sql: "DELETE FROM projects_snapshots WHERE id = ?", arguments: [latest.snapshotID])
        }
        return restored
    }
}
