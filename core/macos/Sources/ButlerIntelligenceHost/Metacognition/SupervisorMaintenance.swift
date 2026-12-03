import ButlerCore
import Foundation

/// What one `supervisor.maintain` prune did (ADR-0027): governed retention, then each memory loop's run or skip.
/// Read strictly: the Supervisor is untrusted, so anything outside the protocol's shape is a violation.
public struct SupervisorMaintenanceReport: Sendable, Equatable {
    public enum Loop: String, Sendable { case fast, session, phase }
    public enum Status: String, Sendable { case completed, skipped, failed }

    public struct LoopRun: Sendable, Equatable {
        public let loop: Loop
        public let status: Status
        public let reason: String
        public let counts: [String: Int]
        /// Microseconds since the epoch, as the Supervisor's clock reports it.
        public let nextDueMicros: Int?
    }

    public let purgedEvents: Int
    public let purgedDeadLetters: Int
    public let loops: [LoopRun]

    static let maxLoops = 3
    static let maxCounts = 32

    init(_ result: [String: JSONValue]) throws {
        guard let events = result["purged_events"]?.intValue, events >= 0,
              let dead = result["purged_dead_letters"]?.intValue, dead >= 0,
              case .array(let items)? = result["loops"], items.count <= Self.maxLoops
        else { throw SupervisorClientError.protocolViolation("maintain result") }
        purgedEvents = events
        purgedDeadLetters = dead
        loops = try items.map(Self.loopRun)
    }

    private static func loopRun(_ item: JSONValue) throws -> LoopRun {
        guard case .object(let run) = item,
              let loop = run["loop"]?.stringValue.flatMap(Loop.init(rawValue:)),
              let status = run["status"]?.stringValue.flatMap(Status.init(rawValue:)),
              let reason = run["reason"]?.stringValue, (1...200).contains(reason.count)
        else { throw SupervisorClientError.protocolViolation("maintain loop") }
        var counts: [String: Int] = [:]
        if case .object(let raw)? = run["counts"] {
            guard raw.count <= maxCounts else { throw SupervisorClientError.protocolViolation("maintain counts") }
            for (key, value) in raw {
                guard let count = value.intValue, count >= 0 else {
                    throw SupervisorClientError.protocolViolation("maintain counts")
                }
                counts[key] = count
            }
        }
        var nextDue: Int?
        switch run["next_due_us"] {
        case nil, .null?: nextDue = nil
        case let value?:
            guard let micros = value.intValue, micros >= 0 else { throw SupervisorClientError.protocolViolation("maintain due") }
            nextDue = micros
        }
        return LoopRun(loop: loop, status: status, reason: reason, counts: counts, nextDueMicros: nextDue)
    }
}

/// When the daily prune is due: `every` after the last success; after a failure, not again for `retryAfter`.
public struct SupervisorMaintenanceSchedule: Sendable, Equatable {
    public let every: TimeInterval
    public let retryAfter: TimeInterval
    public private(set) var lastSuccess: Date?
    public private(set) var lastFailure: Date?

    public init(every: TimeInterval = 24 * 3600, retryAfter: TimeInterval = 3600, lastSuccess: Date?) {
        self.every = every
        self.retryAfter = retryAfter
        self.lastSuccess = lastSuccess
    }

    public func isDue(at now: Date) -> Bool {
        if let lastFailure, now.timeIntervalSince(lastFailure) < retryAfter { return false }
        guard let lastSuccess else { return true }
        return now.timeIntervalSince(lastSuccess) >= every
    }

    public mutating func recordSuccess(at now: Date) {
        lastSuccess = now
        lastFailure = nil
    }

    public mutating func recordFailure(at now: Date) {
        lastFailure = now
    }
}

extension SupervisorClient {
    /// One prune. In the phase epoch the Supervisor's memory agent calls models through the host handler, hence
    /// the long timeout; a prune already running comes back as a retryable `conflict` refusal.
    public func maintain(milestone: Bool = false) async throws -> SupervisorMaintenanceReport {
        try SupervisorMaintenanceReport(
            try await call("supervisor.maintain", params: ["milestone": .bool(milestone)], timeout: .seconds(300)))
    }
}
