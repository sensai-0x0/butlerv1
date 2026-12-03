import ButlerCore
import ButlerIntelligenceHost
import Foundation
import GRDB

/// Supervisor outbox (S4): sealed, shape-only events waiting for delivery. Bounded; delivery is at least once and
/// the Supervisor deduplicates by event id.
public struct SupervisorOutboxItem: Sendable, Equatable {
    public let seq: Int64
    public let event: SupervisorEvent
    public let attempts: Int
}

extension EncryptedStore {
    public static let supervisorOutboxCapacity = 10_000

    /// Opaque, installation-keyed reference for a raw identifier (session or request id): equal inputs map to the
    /// same reference, but the reference reveals nothing without this store's key.
    public nonisolated func supervisorRef(_ prefix: String, _ raw: String) -> String {
        "\(prefix)-" + String(Self.computeBlindIndex("supervisor|\(prefix)|\(raw)", key: blindIndexKey).prefix(32))
    }

    public nonisolated var supervisorWorkspaceID: String { supervisorRef("ws", "workspace") }

    /// The telemetry record and the events it produces are written in one transaction.
    public func appendTelemetryEvent(_ event: TelemetryEvent, supervisorEvents: [SupervisorEvent]) async throws {
        let blob = try seal(event)
        let sealed = try supervisorEvents.map { try (event: $0, blob: seal($0)) }
        try await dbPool.write { db in
            try db.execute(sql: "INSERT OR REPLACE INTO telemetry_events (id, category, metric_name, timestamp_ms, payload)"
                           + " VALUES (?, ?, ?, ?, ?)",
                           arguments: [event.eventID, event.category, event.metricName, event.timestampMs, blob])
            try Self.insertOutbox(db, sealed, nowMs: event.timestampMs)
        }
    }

    public func enqueueSupervisorEvents(_ events: [SupervisorEvent], nowMs: Int64) async throws {
        guard !events.isEmpty else { return }
        let sealed = try events.map { try (event: $0, blob: seal($0)) }
        try await dbPool.write { db in try Self.insertOutbox(db, sealed, nowMs: nowMs) }
    }

    private static func insertOutbox(_ db: Database, _ items: [(event: SupervisorEvent, blob: Data)], nowMs: Int64) throws {
        for item in items {
            try db.execute(sql: "INSERT OR IGNORE INTO supervisor_outbox (event_id, created_at_ms, payload) VALUES (?, ?, ?)",
                           arguments: [item.event.eventId, nowMs, item.blob])
        }
        // Bounded: if the Supervisor is unreachable for a long time, the oldest events go first.
        try db.execute(sql: "DELETE FROM supervisor_outbox WHERE seq NOT IN"
                       + " (SELECT seq FROM supervisor_outbox ORDER BY seq DESC LIMIT ?)",
                       arguments: [supervisorOutboxCapacity])
    }

    /// Events due for delivery, oldest first.
    public func pendingSupervisorEvents(limit: Int = 100, nowMs: Int64) async throws -> [SupervisorOutboxItem] {
        let rows = try await dbPool.read { db in
            try Row.fetchAll(db, sql: "SELECT seq, attempts, payload FROM supervisor_outbox WHERE next_attempt_ms <= ?"
                             + " ORDER BY seq LIMIT ?", arguments: [nowMs, limit])
        }
        return rows.compactMap { row in
            guard let event = try? open(row["payload"] as Data, as: SupervisorEvent.self) else { return nil }
            return SupervisorOutboxItem(seq: row["seq"], event: event, attempts: row["attempts"])
        }
    }

    /// The Supervisor accepted, deduplicated or dead-lettered them: in every case they are delivered.
    public func markSupervisorEventsDelivered(_ seqs: [Int64]) async throws {
        guard !seqs.isEmpty else { return }
        try await dbPool.write { db in
            try db.execute(sql: "DELETE FROM supervisor_outbox WHERE seq IN (\(seqs.map { _ in "?" }.joined(separator: ",")))",
                           arguments: StatementArguments(seqs))
        }
    }

    public func deferSupervisorEvents(_ seqs: [Int64], untilMs: Int64) async throws {
        guard !seqs.isEmpty else { return }
        try await dbPool.write { db in
            try db.execute(sql: "UPDATE supervisor_outbox SET attempts = attempts + 1, next_attempt_ms = ?"
                           + " WHERE seq IN (\(seqs.map { _ in "?" }.joined(separator: ",")))",
                           arguments: StatementArguments([untilMs] + seqs))
        }
    }

    public func supervisorOutboxCount() async throws -> Int {
        try await dbPool.read { db in try Int.fetchOne(db, sql: "SELECT count(*) FROM supervisor_outbox") ?? 0 }
    }
}
