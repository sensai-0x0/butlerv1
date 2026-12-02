import ButlerCore
@testable import ButlerMacHostKit
import Foundation
import Testing

/// Records UI events emitted by the bridge so tests can assert on them.
private actor EventLog {
    var events: [BridgeUIEvent] = []
    func append(_ event: BridgeUIEvent) { events.append(event) }

    var activityRevisions: [Int] {
        events.compactMap { if case let .chromeActivity(a) = $0 { a.revision } else { nil } }
    }
}

@Suite("activity_sync over butler-bridge")
struct BridgeSyncTests {
    private func activity(revision: Int, sites: [String] = ["Linear", "Claude"]) -> [String: JSONValue] {
        [
            "revision": .int(revision),
            "enabled": .bool(true),
            "mode": .string("listening"),
            "recordingSteps": .int(0),
            "runs": .array([.object([
                "startedAt": .int(1), "endedAt": .int(2), "live": .bool(true), "stepCount": .int(3),
                "sites": .array(sites.map { .string($0) }),
                "workflow": .object(["id": .string("wf_005"), "name": .string("Bug triage"), "confidence": .double(0.97)])
            ])])
        ]
    }

    private func envelope(_ payload: [String: JSONValue]) throws -> BridgeEnvelope {
        BridgeEnvelope(
            msgId: UUID().uuidString,
            sourceClient: .chrome,
            generation: 1,
            sentAtMs: 1,
            typedPayload: try BridgePayload.decode(type: .activitySync, from: payload)
        )
    }

    @Test("activity reaches the UI, stale revisions are dropped, and hello resets them")
    func activityIsRevisioned() async throws {
        let server = BridgeServerActor(controller: Controller(clock: SystemClock()), consentStore: FakeConsentStore())
        let log = EventLog()
        await server.setUIEventHandler { await log.append($0) }

        _ = await server.handleEnvelope(try envelope(activity(revision: 2)))
        _ = await server.handleEnvelope(try envelope(activity(revision: 1)))
        _ = await server.handleEnvelope(try envelope(activity(revision: 3)))
        #expect(await log.activityRevisions == [2, 3])

        _ = await server.handleEnvelope(makeEnvelope(.hello))
        _ = await server.handleEnvelope(try envelope(activity(revision: 1)))
        #expect(await log.activityRevisions == [2, 3, 1])
    }

    @Test("activity_sync replies with nothing")
    func activityHasNoReply() async throws {
        let server = BridgeServerActor(controller: Controller(clock: SystemClock()), consentStore: FakeConsentStore())
        #expect(await server.handleEnvelope(try envelope(activity(revision: 1))) == nil)
    }

    @Test("payloads outside the contract are refused at decode time")
    func malformedActivityRejected() {
        var urlSmuggled = activity(revision: 1)
        urlSmuggled["runs"] = .array([.object([
            "startedAt": .int(1), "endedAt": .int(2), "live": .bool(true), "stepCount": .int(2),
            "sites": .array([.string("GitHub")]), "workflow": .null,
            "url": .string("https://github.com/acme/secret/pull/1")
        ])])
        var overConfident = activity(revision: 1)
        overConfident["runs"] = .array([.object([
            "startedAt": .int(1), "endedAt": .int(2), "live": .bool(true), "stepCount": .int(2),
            "sites": .array([.string("Linear")]),
            "workflow": .object(["id": .string("wf_005"), "name": .string("Bug triage"), "confidence": .double(1.4)])
        ])])
        let tooManySites = activity(revision: 1, sites: (0..<9).map { "Site \($0)" })

        for bad in [urlSmuggled, overConfident, tooManySites, ["revision": .string("nope")]] {
            #expect(throws: (any Error).self) { try BridgePayload.decode(type: .activitySync, from: bad) }
        }
    }
}
