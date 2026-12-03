import ButlerCore
import Foundation
@testable import ButlerIntelligenceHost
import Testing

/// `supervisor.maintain` (ADR-0027): the typed client call and its strict reading of the Supervisor's reply.
@Suite struct SupervisorMaintenanceTests {
    func next(_ transport: InMemoryTransport) async throws -> [String: JSONValue] {
        var iterator = transport.sentToRuntime.makeAsyncIterator()
        let body = try #require(await iterator.next())
        guard case .object(let object) = try JSONDecoder().decode(JSONValue.self, from: body) else { throw CancellationError() }
        return object
    }

    func reply(_ to: String, _ result: [String: JSONValue]) -> JSONValue {
        .object(["protocol_version": .int(1), "id": .string("s-\(to)"), "in_reply_to": .string(to), "result": .object(result)])
    }

    static let goodResult: [String: JSONValue] = [
        "purged_events": .int(4), "purged_dead_letters": .int(1),
        "loops": .array([
            .object(["loop": .string("fast"), "status": .string("completed"), "reason": .string("ran"),
                     "counts": .object(["promoted": .int(2)]), "next_due_us": .int(1_000)]),
            .object(["loop": .string("phase"), "status": .string("skipped"), "reason": .string("not due"),
                     "counts": .object([:]), "next_due_us": .null]),
        ]),
    ]

    @Test func sendsMilestoneAndReadsTheReport() async throws {
        let transport = InMemoryTransport()
        let client = SupervisorClient(transport: transport)
        await client.start()
        let call = Task { try await client.maintain(milestone: true) }
        let request = try await next(transport)
        #expect(request["method"] == .string("supervisor.maintain"))
        #expect(request["params"] == .object(["milestone": .bool(true)]))
        guard case .string(let id)? = request["id"] else { Issue.record("no id"); return }
        try transport.deliver(reply(id, Self.goodResult))
        let report = try await call.value
        #expect(report.purgedEvents == 4 && report.purgedDeadLetters == 1)
        #expect(report.loops.map(\.loop) == [.fast, .phase])
        #expect(report.loops[0].status == .completed && report.loops[0].counts == ["promoted": 2])
        #expect(report.loops[0].nextDueMicros == 1_000 && report.loops[1].nextDueMicros == nil)
    }

    @Test func rejectsAMalformedReport() async throws {
        let bad: [[String: JSONValue]] = [
            Self.goodResult.merging(["purged_events": .int(-1)]) { $1 },
            Self.goodResult.merging(["loops": .array([.object(["loop": .string("weekly"), "status": .string("completed"),
                                                               "reason": .string("x")])])]) { $1 },
            Self.goodResult.merging(["loops": .array([.object(["loop": .string("fast"), "status": .string("done"),
                                                               "reason": .string("x")])])]) { $1 },
            Self.goodResult.merging(["loops": .array(Array(repeating: .object(["loop": .string("fast"),
                "status": .string("completed"), "reason": .string("x")]), count: 4))]) { $1 },
        ]
        for result in bad {
            let transport = InMemoryTransport()
            let client = SupervisorClient(transport: transport)
            await client.start()
            let call = Task { try await client.maintain() }
            let request = try await next(transport)
            guard case .string(let id)? = request["id"] else { Issue.record("no id"); return }
            try transport.deliver(reply(id, result))
            await #expect(throws: SupervisorClientError.self) { try await call.value }
        }
    }

    @Test func isAnAllowedMethod() {
        #expect(SupervisorEnvelope.methods.contains("supervisor.maintain"))
    }
}

/// When the daily prune is due: once a day after the last success, sooner never, and a failure backs off an hour.
@Suite struct SupervisorMaintenanceScheduleTests {
    @Test func dueOncePerIntervalAndBacksOffAfterAFailure() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        var schedule = SupervisorMaintenanceSchedule(every: 24 * 3600, retryAfter: 3600, lastSuccess: nil)
        #expect(schedule.isDue(at: start))
        schedule.recordSuccess(at: start)
        #expect(!schedule.isDue(at: start.addingTimeInterval(23 * 3600)))
        #expect(schedule.isDue(at: start.addingTimeInterval(24 * 3600)))
        let failedAt = start.addingTimeInterval(24 * 3600)
        schedule.recordFailure(at: failedAt)
        #expect(!schedule.isDue(at: failedAt.addingTimeInterval(1800)))
        #expect(schedule.isDue(at: failedAt.addingTimeInterval(3600)))
    }
}
