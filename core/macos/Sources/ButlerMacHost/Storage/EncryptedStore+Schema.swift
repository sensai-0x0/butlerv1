import ButlerCore
import CryptoKit
import Foundation
import GRDB

// Schema migrations for EncryptedStore, moved here unchanged from EncryptedStore.swift (file size limit).
// Migration names are stable identifiers: never rename or reorder them.
extension EncryptedStore {
    static func migrate(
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

        migrator.registerMigration("v10_lessons") { db in
            // ADR-0021: lessons the person approved (sealed). Proposals wait in memory; a row exists only after
            // approval, so nothing a model suggests is stored without the person's decision.
            try db.create(table: "lessons", ifNotExists: true) { t in
                t.column("id", .text).primaryKey()
                t.column("normalized_hash", .text).notNull().unique()
                t.column("created_at_ms", .integer).notNull().indexed()
                t.column("payload", .blob).notNull()
            }
        }

        migrator.registerMigration("v11_supervisor_outbox") { db in
            // Supervisor S4: shape-only events waiting for delivery to the Supervisor process (sealed; at least
            // once; the Supervisor deduplicates by event_id). Written in the same transaction as their source.
            try db.create(table: "supervisor_outbox", ifNotExists: true) { t in
                t.autoIncrementedPrimaryKey("seq")
                t.column("event_id", .text).notNull().unique()
                t.column("created_at_ms", .integer).notNull()
                t.column("attempts", .integer).notNull().defaults(to: 0)
                t.column("next_attempt_ms", .integer).notNull().defaults(to: 0)
                t.column("payload", .blob).notNull()
            }
        }

        try migrator.migrate(dbPool)
    }
}
