import ButlerCore
import CryptoKit
import Foundation
import GRDB
import os

private let storeLogger = Logger(subsystem: "com.metacogna.butler", category: "store")

/// Hardened local SQLite store (`GRDB DatabasePool` in WAL mode) with versioned
/// AES-256-GCM envelope encryption (`CryptoKit`), HMAC blind indexing, `secure_delete`,
/// per-row decode isolation, pagination, `task_only` scrubbing, and full privacy purge.
public actor EncryptedStore: StorePort {
    public enum StoreError: Error, Sendable, Equatable {
        case encryptionFailed
        case keyMismatch
        case integrityCheckFailed(String)
        case invalidEnvelope
    }

    private static let envelopeMagic: [UInt8] = [0x42, 0x54, 0x4C, 0x52] // "BTLR"
    private static let envelopeVersion: UInt8 = 1
    private static let headerLength = 4 + 1 + 8 // magic(4) + version(1) + keyID(8)

    let dbPool: DatabasePool
    private let dbURL: URL
    private let encryptionKey: SymmetricKey
    private let keyID: Data
    private let blindIndexKey: SymmetricKey
    public private(set) var corruptedRowCount: Int = 0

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
        self.dbURL = dbURL
        self.encryptionKey = encryptionKey
        self.keyID = KeychainService.keyFingerprint(for: encryptionKey)
        self.blindIndexKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: encryptionKey,
            salt: Data("com.metacogna.butler.blind-index.v1".utf8),
            info: Data("projects.project_name".utf8),
            outputByteCount: 32
        )

        // Pre-migration backup when upgrading an existing database
        let existedBefore = FileManager.default.fileExists(atPath: dbURL.path)
        if existedBefore {
            let backupURL = baseDir.appendingPathComponent("butler.sqlite.pre-migration.bak")
            try? FileManager.default.removeItem(at: backupURL)
            try? FileManager.default.copyItem(at: dbURL, to: backupURL)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backupURL.path)
        }

        var config = Configuration()
        config.foreignKeysEnabled = true
        config.busyMode = .timeout(5.0)
        config.prepareDatabase { db in
            try db.execute(sql: "PRAGMA foreign_keys = ON")
            try db.execute(sql: "PRAGMA secure_delete = ON")
            try db.execute(sql: "PRAGMA synchronous = NORMAL")
        }

        self.dbPool = try DatabasePool(path: dbURL.path, configuration: config)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dbURL.path)

        // Verify SQLite structural health on open
        let checkStatus: String = try dbPool.read { db in
            try String.fetchOne(db, sql: "PRAGMA quick_check") ?? "unknown"
        }
        guard checkStatus.lowercased() == "ok" else {
            throw StoreError.integrityCheckFailed(checkStatus)
        }

        try Self.migrate(dbPool, blindIndexKey: blindIndexKey, encryptionKey: encryptionKey, keyID: keyID)
    }

    private static func migrate(
        _ dbPool: DatabasePool,
        blindIndexKey: SymmetricKey,
        encryptionKey: SymmetricKey,
        keyID: Data
    ) throws {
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

        migrator.registerMigration("v2_mvp_hardening") { db in
            // 1. First-class approvals table
            try db.create(table: "approvals", ifNotExists: true) { t in
                t.column("id", .text).primaryKey()
                t.column("task_id", .text).indexed()
                t.column("run_id", .text).indexed()
                t.column("step_id", .text).notNull()
                t.column("status", .text).notNull()
                t.column("decided_at", .text)
                t.column("payload", .blob).notNull()
            }

            // 2. Persisted connector configs & authorized roots (survives restarts)
            try db.create(table: "connector_configs", ifNotExists: true) { t in
                t.column("connector_id", .text).primaryKey()
                t.column("enabled", .boolean).notNull().defaults(to: true)
                t.column("updated_at", .text).notNull()
                t.column("payload", .blob).notNull()
            }

            // 3. Strictly separated observed transitions table (default-off learning)
            try db.create(table: "observed_transitions", ifNotExists: true) { t in
                t.column("id", .text).primaryKey()
                t.column("consent_generation", .integer).notNull().indexed()
                t.column("captured_at", .text).notNull()
                t.column("payload", .blob).notNull()
            }

            // 4. Versioned workflows & prompts
            try db.create(table: "workflow_versions", ifNotExists: true) { t in
                t.column("id", .text).primaryKey()
                t.column("workflow_id", .text).notNull().indexed()
                t.column("version", .integer).notNull()
                t.column("created_at", .text).notNull()
                t.column("payload", .blob).notNull()
            }
            try db.create(table: "prompt_versions", ifNotExists: true) { t in
                t.column("id", .text).primaryKey()
                t.column("tool_name", .text).notNull().indexed()
                t.column("version", .integer).notNull()
                t.column("created_at", .text).notNull()
                t.column("payload", .blob).notNull()
            }

            // 5. Local encrypted telemetry events for latency SLAs & pilot KPIs
            try db.create(table: "telemetry_events", ifNotExists: true) { t in
                t.column("id", .text).primaryKey()
                t.column("category", .text).notNull().indexed()
                t.column("metric_name", .text).notNull().indexed()
                t.column("timestamp_ms", .integer).notNull().indexed()
                t.column("payload", .blob).notNull()
            }

            // 6. Add run_id index to tool_calls for fast task_only scrubbing & audit drill-down
            let toolCallColumns = try db.columns(in: "tool_calls").map(\.name)
            if !toolCallColumns.contains("run_id") {
                try db.alter(table: "tool_calls") { t in
                    t.add(column: "run_id", .text).indexed()
                }
            }

            // 7. Rebuild projects_records without plaintext project_name (replace with HMAC blind index)
            let projectColumns = try db.columns(in: "projects_records").map(\.name)
            if projectColumns.contains("project_name") {
                try db.create(table: "projects_records_v2", ifNotExists: true) { t in
                    t.column("id", .text).primaryKey()
                    t.column("project_name_hmac", .text).notNull().indexed()
                    t.column("payload", .blob).notNull()
                    t.column("last_updated", .text).notNull()
                }

                let rows = try Row.fetchAll(db, sql: "SELECT id, project_name, payload, last_updated FROM projects_records")
                for row in rows {
                    let id: String = row["id"]
                    let name: String = row["project_name"]
                    let payload: Data = row["payload"]
                    let lastUpdated: String = row["last_updated"]
                    let hmac = Self.computeBlindIndex(name, key: blindIndexKey)
                    try db.execute(
                        sql: "INSERT OR REPLACE INTO projects_records_v2 (id, project_name_hmac, payload, last_updated) VALUES (?, ?, ?, ?)",
                        arguments: [id, hmac, payload, lastUpdated]
                    )
                }
                try db.drop(table: "projects_records")
                try db.rename(table: "projects_records_v2", to: "projects_records")
            }

            // 8. Index audit_events timestamp for fast pagination
            try db.create(index: "idx_audit_events_timestamp", on: "audit_events", columns: ["timestamp"], ifNotExists: true)
            _ = encryptionKey
            _ = keyID
        }

        migrator.registerMigration("v3_routines_history") { db in
            // Saved routines (task-uiux 6.3) and applied-change history (Phase 3 retention).
            // Payloads are sealed like every other table; history never stores the text itself.
            try db.create(table: "routines", ifNotExists: true) { t in
                t.column("id", .text).primaryKey()
                t.column("updated_at", .text).notNull()
                t.column("payload", .blob).notNull()
            }
            try db.create(table: "history_entries", ifNotExists: true) { t in
                t.column("id", .text).primaryKey()
                t.column("at_ms", .integer).notNull().indexed()
                t.column("payload", .blob).notNull()
            }
        }

        migrator.registerMigration("v4_workflow_drafts") { db in
            // Building-mode recordings received from Chrome over butler-bridge (workflow_draft).
            try db.create(table: "workflow_drafts", ifNotExists: true) { t in
                t.column("id", .text).primaryKey()
                t.column("created_at_ms", .integer).notNull().indexed()
                t.column("payload", .blob).notNull()
            }
        }

        migrator.registerMigration("v5_goals") { db in
            // Guided Goals (ADR-0010): user content, sealed like every other table.
            try db.create(table: "goals", ifNotExists: true) { t in
                t.column("id", .text).primaryKey()
                t.column("updated_at_ms", .integer).notNull().indexed()
                t.column("payload", .blob).notNull()
            }
        }

        migrator.registerMigration("v6_goal_documents") { db in
            // One row per goal document; all versions live in the sealed payload.
            try db.create(table: "goal_documents", ifNotExists: true) { t in
                t.column("goal_id", .text).notNull().indexed()
                t.column("spec_id", .text).notNull()
                t.column("payload", .blob).notNull()
                t.primaryKey(["goal_id", "spec_id"])
            }
        }

        migrator.registerMigration("v7_goal_episodes") { db in
            // Finished-goal memory, written only with local-learning consent (ADR-0010).
            try db.create(table: "goal_episodes", ifNotExists: true) { t in
                t.column("goal_id", .text).primaryKey()
                t.column("completed_at_ms", .integer).notNull()
                t.column("payload", .blob).notNull()
            }
        }

        migrator.registerMigration("v8_conversations") { db in
            // D3: every conversation keeps sealed metadata (counts, tokens, models, timestamps);
            // turn text is written only when the person saves the conversation.
            try db.create(table: "conversations", ifNotExists: true) { t in
                t.column("id", .text).primaryKey()
                t.column("updated_at_ms", .integer).notNull().indexed()
                t.column("payload", .blob).notNull()
            }
            try db.create(table: "conversation_turns", ifNotExists: true) { t in
                t.column("id", .text).primaryKey()
                t.column("conversation_id", .text).notNull().indexed()
                t.column("at_ms", .integer).notNull()
                t.column("payload", .blob).notNull()
            }
        }

        migrator.registerMigration("v9_suggested_goals") { db in
            // P6: approved model-suggested goals from Ask (sealed), kept apart from Guided Goals.
            // A row exists only after the person approves a suggestion.
            try db.create(table: "suggested_goals", ifNotExists: true) { t in
                t.column("id", .text).primaryKey()
                t.column("updated_at_ms", .integer).notNull().indexed()
                t.column("payload", .blob).notNull()
            }
        }

        try migrator.migrate(dbPool)
    }

    // MARK: - Health, Pragmas & WAL Checkpointing

    public func quickCheckOK() async throws -> Bool {
        let status: String = try await dbPool.read { db in
            try String.fetchOne(db, sql: "PRAGMA quick_check") ?? "error"
        }
        return status.lowercased() == "ok"
    }

    public func journalMode() async throws -> String {
        try await dbPool.read { db in
            try String.fetchOne(db, sql: "PRAGMA journal_mode") ?? "unknown"
        }
    }

    public func secureDeleteEnabled() async throws -> Bool {
        let val: Int = try await dbPool.read { db in
            try Int.fetchOne(db, sql: "PRAGMA secure_delete") ?? 0
        }
        return val != 0
    }

    public func checkpointWAL() async {
        do {
            try await dbPool.writeWithoutTransaction { db in
                try db.execute(sql: "PRAGMA wal_checkpoint(TRUNCATE)")
            }
        } catch {
            storeLogger.error("WAL checkpoint failed")
        }
    }

    /// Synchronous best-effort WAL checkpoint safe for `applicationWillTerminate`.
    public nonisolated func checkpointWALSync() {
        try? dbPool.writeWithoutTransaction { db in
            try db.execute(sql: "PRAGMA wal_checkpoint(TRUNCATE)")
        }
    }

    // MARK: - Versioned AES-256-GCM Envelope & Blind Index

    private static func computeBlindIndex(_ text: String, key: SymmetricKey) -> String {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let mac = HMAC<SHA256>.authenticationCode(for: Data(normalized.utf8), using: key)
        return mac.map { String(format: "%02x", $0) }.joined()
    }

    func seal<T: Encodable>(_ value: T) throws -> Data {
        let raw = try JSONEncoder().encode(value)
        let sealed = try AES.GCM.seal(raw, using: encryptionKey)
        guard let combined = sealed.combined else {
            throw StoreError.encryptionFailed
        }
        var envelope = Data()
        envelope.reserveCapacity(Self.headerLength + combined.count)
        envelope.append(contentsOf: Self.envelopeMagic)
        envelope.append(Self.envelopeVersion)
        envelope.append(keyID)
        envelope.append(combined)
        return envelope
    }

    private func open<T: Decodable>(_ data: Data, as type: T.Type) throws -> T {
        let cipherData: Data
        if data.count > Self.headerLength && Array(data.prefix(4)) == Self.envelopeMagic {
            let version = data[data.startIndex + 4]
            guard version == Self.envelopeVersion else {
                throw StoreError.invalidEnvelope
            }
            let storedKeyID = data.subdata(in: (data.startIndex + 5)..<(data.startIndex + Self.headerLength))
            guard storedKeyID == keyID else {
                throw StoreError.keyMismatch
            }
            cipherData = data.subdata(in: (data.startIndex + Self.headerLength)..<data.endIndex)
        } else {
            // Backwards-compatible decode for legacy v1 unprefixed AES-GCM blobs
            cipherData = data
        }

        let box = try AES.GCM.SealedBox(combined: cipherData)
        let plain = try AES.GCM.open(box, using: encryptionKey)
        return try JSONDecoder().decode(T.self, from: plain)
    }

    /// Per-row decode isolation: skips corrupt/unreadable rows instead of wiping entire list views.
    func decodeRows<T: Decodable>(_ blobs: [Data], as type: T.Type, table: String) -> [T] {
        var results: [T] = []
        results.reserveCapacity(blobs.count)
        for blob in blobs {
            do {
                results.append(try open(blob, as: type))
            } catch {
                corruptedRowCount += 1
                storeLogger.error("Skipped unreadable encrypted row in table \(table, privacy: .public)")
            }
        }
        return results
    }

    // MARK: - StorePort: Tasks

    public func saveTask(_ task: TaskEnvelope) async throws {
        let blob = try seal(task)
        let now = ISO8601DateFormatter().string(from: Date())
        try await dbPool.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO tasks (id, status, payload, updated_at) VALUES (?, ?, ?, ?)",
                arguments: [task.taskID, task.status.rawValue, blob, now]
            )
        }
    }

    public func loadTask(id: String) async throws -> TaskEnvelope? {
        let blob: Data? = try await dbPool.read { db in
            try Data.fetchOne(db, sql: "SELECT payload FROM tasks WHERE id = ?", arguments: [id])
        }
        guard let blob else { return nil }
        return try open(blob, as: TaskEnvelope.self)
    }

    public func listTasks() async throws -> [TaskEnvelope] {
        try await listTasks(limit: 200, offset: 0)
    }

    public func listTasks(limit: Int, offset: Int = 0) async throws -> [TaskEnvelope] {
        let blobs: [Data] = try await dbPool.read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM tasks ORDER BY updated_at DESC LIMIT ? OFFSET ?", arguments: [limit, offset])
        }
        return decodeRows(blobs, as: TaskEnvelope.self, table: "tasks")
    }

    // MARK: - StorePort: Workflows & Versions

    public func saveWorkflow(_ workflow: Workflow) async throws {
        let blob = try seal(workflow)
        try await dbPool.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO workflows (id, created_from, payload) VALUES (?, ?, ?)",
                arguments: [workflow.workflowID, workflow.createdFrom.rawValue, blob]
            )
        }
    }

    public func listWorkflows() async throws -> [Workflow] {
        let blobs: [Data] = try await dbPool.read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM workflows")
        }
        return decodeRows(blobs, as: Workflow.self, table: "workflows")
    }

    public func deleteWorkflow(id: String) async throws {
        try await dbPool.write { db in
            try db.execute(sql: "DELETE FROM workflows WHERE id = ?", arguments: [id])
            try db.execute(sql: "DELETE FROM workflow_versions WHERE workflow_id = ?", arguments: [id])
        }
    }

    public func saveWorkflowVersion(_ record: WorkflowVersionRecord) async throws {
        let blob = try seal(record)
        try await dbPool.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO workflow_versions (id, workflow_id, version, created_at, payload) VALUES (?, ?, ?, ?, ?)",
                arguments: [record.versionID, record.workflowID, record.version, record.createdAt, blob]
            )
        }
    }

    public func listWorkflowVersions(workflowID: String) async throws -> [WorkflowVersionRecord] {
        let blobs: [Data] = try await dbPool.read { db in
            try Data.fetchAll(
                db,
                sql: "SELECT payload FROM workflow_versions WHERE workflow_id = ? ORDER BY version DESC",
                arguments: [workflowID]
            )
        }
        return decodeRows(blobs, as: WorkflowVersionRecord.self, table: "workflow_versions")
    }

    // MARK: - StorePort: Runs & ToolCalls

    public func saveRun(_ run: WorkflowRun) async throws {
        let blob = try seal(run)
        try await dbPool.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO runs (id, task_id, started_at, payload) VALUES (?, ?, ?, ?)",
                arguments: [run.runID, run.taskID, run.startedAt, blob]
            )
        }
    }

    public func listRuns() async throws -> [WorkflowRun] {
        try await listRuns(limit: 200, offset: 0)
    }

    public func listRuns(limit: Int, offset: Int = 0) async throws -> [WorkflowRun] {
        let blobs: [Data] = try await dbPool.read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM runs ORDER BY started_at DESC LIMIT ? OFFSET ?", arguments: [limit, offset])
        }
        return decodeRows(blobs, as: WorkflowRun.self, table: "runs")
    }

    public func appendToolCall(_ call: ToolCall) async throws {
        let blob = try seal(call)
        try await dbPool.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO tool_calls (id, run_id, idempotency_key, started_at, payload) VALUES (?, ?, ?, ?, ?)",
                arguments: [call.callID, call.runID, call.idempotencyKey, call.startedAt, blob]
            )
        }
    }

    public func findToolCall(idempotencyKey: String) async throws -> ToolCall? {
        let blobs: [Data] = try await dbPool.read { db in
            try Data.fetchAll(
                db,
                sql: "SELECT payload FROM tool_calls WHERE idempotency_key = ? ORDER BY started_at DESC",
                arguments: [idempotencyKey]
            )
        }
        for call in decodeRows(blobs, as: ToolCall.self, table: "tool_calls") {
            if call.result != nil {
                return call
            }
        }
        return nil
    }

    public func listToolCalls(runID: String? = nil) async throws -> [ToolCall] {
        let blobs: [Data] = try await dbPool.read { db in
            if let runID {
                return try Data.fetchAll(
                    db,
                    sql: "SELECT payload FROM tool_calls WHERE run_id = ? ORDER BY started_at ASC",
                    arguments: [runID]
                )
            }
            return try Data.fetchAll(db, sql: "SELECT payload FROM tool_calls ORDER BY started_at DESC LIMIT 200")
        }
        return decodeRows(blobs, as: ToolCall.self, table: "tool_calls")
    }

    /// Privacy Test #4 (`task_only` retention): replaces raw selected/note text in persisted ToolCall
    /// arguments with a non-reversible SHA-256 fingerprint + byte count once the run completes or cancels.
    public func scrubTaskSensitiveToolArgs(runID: String) async throws {
        let calls = try await listToolCalls(runID: runID)
        let sensitiveKeys: Set<String> = ["note_text", "selectionText", "text", "draft_text", "content"]
        for var call in calls {
            var modified = false
            for key in sensitiveKeys {
                if case let .string(raw) = call.arguments[key], !raw.hasPrefix("[redacted:sha256:") {
                    let digest = SHA256.hash(data: Data(raw.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
                    call.arguments[key] = .string("[redacted:sha256:\(digest):len=\(raw.utf8.count)]")
                    modified = true
                }
            }
            if modified {
                try await appendToolCall(call)
            }
        }
    }

    // MARK: - StorePort: Approvals

    public func saveApproval(_ approval: ApprovalRecord) async throws {
        let blob = try seal(approval)
        try await dbPool.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO approvals (id, task_id, run_id, step_id, status, decided_at, payload) VALUES (?, ?, ?, ?, ?, ?, ?)",
                arguments: [
                    approval.approvalID,
                    approval.taskID,
                    approval.runID,
                    approval.stepID,
                    approval.status.rawValue,
                    approval.decidedAt,
                    blob
                ]
            )
        }
    }

    public func listApprovals(taskID: String? = nil) async throws -> [ApprovalRecord] {
        let blobs: [Data] = try await dbPool.read { db in
            if let taskID {
                return try Data.fetchAll(
                    db,
                    sql: "SELECT payload FROM approvals WHERE task_id = ? ORDER BY decided_at DESC",
                    arguments: [taskID]
                )
            }
            return try Data.fetchAll(db, sql: "SELECT payload FROM approvals ORDER BY decided_at DESC LIMIT 200")
        }
        return decodeRows(blobs, as: ApprovalRecord.self, table: "approvals")
    }

    // MARK: - StorePort: Persisted Connector Configs & Authorized Roots

    public func saveConnectorConfig(_ config: ConnectorConfig) async throws {
        let blob = try seal(config)
        try await dbPool.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO connector_configs (connector_id, enabled, updated_at, payload) VALUES (?, ?, ?, ?)",
                arguments: [config.connectorID, config.enabled, config.updatedAt, blob]
            )
        }
    }

    public func loadConnectorConfig(connectorID: String) async throws -> ConnectorConfig? {
        let blob: Data? = try await dbPool.read { db in
            try Data.fetchOne(
                db,
                sql: "SELECT payload FROM connector_configs WHERE connector_id = ?",
                arguments: [connectorID]
            )
        }
        guard let blob else { return nil }
        return try open(blob, as: ConnectorConfig.self)
    }

    public func listConnectorConfigs() async throws -> [ConnectorConfig] {
        let blobs: [Data] = try await dbPool.read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM connector_configs ORDER BY connector_id ASC")
        }
        return decodeRows(blobs, as: ConnectorConfig.self, table: "connector_configs")
    }

    // MARK: - StorePort: Observed Transitions (Separated Learning Table)

    public func appendObservedTransition(_ transition: ObservedTransition) async throws {
        let blob = try seal(transition)
        try await dbPool.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO observed_transitions (id, consent_generation, captured_at, payload) VALUES (?, ?, ?, ?)",
                arguments: [transition.transitionID, transition.consentGeneration, transition.capturedAt, blob]
            )
        }
    }

    public func listObservedTransitions() async throws -> [ObservedTransition] {
        let blobs: [Data] = try await dbPool.read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM observed_transitions ORDER BY captured_at DESC LIMIT 500")
        }
        return decodeRows(blobs, as: ObservedTransition.self, table: "observed_transitions")
    }

    // MARK: - StorePort: Learning Signals, Audit Events & Telemetry

    public func appendLearningSignal(_ signal: LearningSignal) async throws {
        let blob = try seal(signal)
        try await dbPool.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO learning_signals (id, payload) VALUES (?, ?)",
                arguments: [signal.signalID, blob]
            )
        }
    }

    public func listLearningSignals() async throws -> [LearningSignal] {
        let blobs: [Data] = try await dbPool.read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM learning_signals")
        }
        return decodeRows(blobs, as: LearningSignal.self, table: "learning_signals")
    }

    public func appendAuditEvent(_ event: AuditEvent) async throws {
        let blob = try seal(event)
        try await dbPool.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO audit_events (id, timestamp, payload) VALUES (?, ?, ?)",
                arguments: [event.eventID, event.timestamp, blob]
            )
        }
    }

    public func listAuditEvents() async throws -> [AuditEvent] {
        try await listAuditEvents(limit: 200, offset: 0)
    }

    public func listAuditEvents(limit: Int, offset: Int = 0) async throws -> [AuditEvent] {
        let blobs: [Data] = try await dbPool.read { db in
            try Data.fetchAll(
                db,
                sql: "SELECT payload FROM audit_events ORDER BY timestamp DESC LIMIT ? OFFSET ?",
                arguments: [limit, offset]
            )
        }
        return decodeRows(blobs, as: AuditEvent.self, table: "audit_events")
    }

    public func appendTelemetryEvent(_ event: TelemetryEvent) async throws {
        let blob = try seal(event)
        try await dbPool.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO telemetry_events (id, category, metric_name, timestamp_ms, payload) VALUES (?, ?, ?, ?, ?)",
                arguments: [event.eventID, event.category, event.metricName, event.timestampMs, blob]
            )
        }
    }

    public func listTelemetryEvents(category: String? = nil, limit: Int = 500) async throws -> [TelemetryEvent] {
        let blobs: [Data] = try await dbPool.read { db in
            if let category {
                return try Data.fetchAll(
                    db,
                    sql: "SELECT payload FROM telemetry_events WHERE category = ? ORDER BY timestamp_ms DESC LIMIT ?",
                    arguments: [category, limit]
                )
            }
            return try Data.fetchAll(
                db,
                sql: "SELECT payload FROM telemetry_events ORDER BY timestamp_ms DESC LIMIT ?",
                arguments: [limit]
            )
        }
        return decodeRows(blobs, as: TelemetryEvent.self, table: "telemetry_events")
    }

    // MARK: - Privacy Purges (Inferred vs Full Local History + VACUUM)

    public func purgeAllInferredHistory() async throws {
        try await dbPool.write { db in
            try db.execute(sql: "DELETE FROM learning_signals")
            try db.execute(sql: "DELETE FROM observed_transitions")
            try db.execute(sql: "DELETE FROM goal_episodes")
            try db.execute(sql: "DELETE FROM workflows WHERE created_from = ?", arguments: [WorkflowOriginSource.inferred.rawValue])
        }
    }

    /// Full user-requested `"Delete local history"` (Privacy Test #5): clears tasks, runs, tool calls,
    /// approvals, audit logs, learning signals, observed transitions, snapshots, and telemetry,
    /// then checkpoints WAL and runs `VACUUM` so `secure_delete` wipes freed pages.
    public func purgeAllLocalHistory() async throws {
        try await dbPool.write { db in
            try db.execute(sql: "DELETE FROM tasks")
            try db.execute(sql: "DELETE FROM runs")
            try db.execute(sql: "DELETE FROM tool_calls")
            try db.execute(sql: "DELETE FROM approvals")
            try db.execute(sql: "DELETE FROM audit_events")
            try db.execute(sql: "DELETE FROM learning_signals")
            try db.execute(sql: "DELETE FROM observed_transitions")
            try db.execute(sql: "DELETE FROM goal_episodes")
            try db.execute(sql: "DELETE FROM projects_snapshots")
            try db.execute(sql: "DELETE FROM telemetry_events")
            try db.execute(sql: "DELETE FROM workflows WHERE created_from = ?", arguments: [WorkflowOriginSource.inferred.rawValue])
        }
        try await dbPool.writeWithoutTransaction { db in
            try db.execute(sql: "PRAGMA wal_checkpoint(TRUNCATE)")
            try db.execute(sql: "VACUUM")
        }
    }

    // MARK: - Projects Database Persistence (Blind-Indexed Encrypted SQLite Backend)

    public func saveProjectRecord(_ record: ProjectsRecord) async throws -> ProjectsRecord {
        var assigned = record
        let id = record.recordID ?? UUID().uuidString
        assigned.recordID = id
        let nameHMAC = Self.computeBlindIndex(assigned.project, key: blindIndexKey)
        let lastUpdated = assigned.lastUpdated
        let blob = try seal(assigned)
        try await dbPool.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO projects_records (id, project_name_hmac, payload, last_updated) VALUES (?, ?, ?, ?)",
                arguments: [id, nameHMAC, blob, lastUpdated]
            )
        }
        return assigned
    }

    public func loadProjectRecord(id: String) async throws -> ProjectsRecord? {
        let blob: Data? = try await dbPool.read { db in
            try Data.fetchOne(db, sql: "SELECT payload FROM projects_records WHERE id = ?", arguments: [id])
        }
        guard let blob else { return nil }
        return try open(blob, as: ProjectsRecord.self)
    }

    public func findProjectRecordExact(projectName: String) async throws -> ProjectsRecord? {
        let hmac = Self.computeBlindIndex(projectName, key: blindIndexKey)
        let blob: Data? = try await dbPool.read { db in
            try Data.fetchOne(db, sql: "SELECT payload FROM projects_records WHERE project_name_hmac = ? LIMIT 1", arguments: [hmac])
        }
        guard let blob else { return nil }
        return try open(blob, as: ProjectsRecord.self)
    }

    public func listProjectRecords(limit: Int = 200, offset: Int = 0) async throws -> [ProjectsRecord] {
        let blobs: [Data] = try await dbPool.read { db in
            try Data.fetchAll(
                db,
                sql: "SELECT payload FROM projects_records ORDER BY last_updated DESC LIMIT ? OFFSET ?",
                arguments: [limit, offset]
            )
        }
        return decodeRows(blobs, as: ProjectsRecord.self, table: "projects_records")
    }

    public func saveRollbackSnapshot(_ snapshot: ProjectsRecord, idempotencyKey: String) async throws {
        let blob = try seal(snapshot)
        let now = ISO8601DateFormatter().string(from: Date())
        try await dbPool.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO projects_snapshots (id, record_id, idempotency_key, payload, created_at) VALUES (?, ?, ?, ?, ?)",
                arguments: [UUID().uuidString, snapshot.recordID ?? snapshot.project, idempotencyKey, blob, now]
            )
        }
    }

    public func loadLatestRollbackSnapshot(recordID: String) async throws -> (snapshotID: String, record: ProjectsRecord)? {
        let row: (String, Data)? = try await dbPool.read { db in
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
        try await dbPool.write { db in
            try db.execute(sql: "DELETE FROM projects_snapshots WHERE id = ?", arguments: [latest.snapshotID])
        }
        return restored
    }
}
