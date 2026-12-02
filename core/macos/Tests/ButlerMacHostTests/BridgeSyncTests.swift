import ButlerCore
@testable import ButlerMacHostKit
import CryptoKit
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

@Suite("Chrome ⇄ Mac sync over butler-bridge")
struct BridgeSyncTests {
    private func makeServer() throws -> (BridgeServerActor, EncryptedStore, EventLog, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("butler-sync-\(UUID().uuidString)")
        let store = try EncryptedStore(directoryURL: dir, encryptionKey: SymmetricKey(size: .bits256))
        let keychain = KeychainService(service: "com.metacogna.butler.tests.\(UUID().uuidString)")
        let server = BridgeServerActor(controller: Controller(clock: SystemClock()), consentStore: keychain, library: store)
        return (server, store, EventLog(), dir)
    }

    private func envelope(_ type: BridgeEnvelope.MessageType, _ payload: [String: JSONValue]) -> BridgeEnvelope {
        BridgeEnvelope(msgId: UUID().uuidString, sourceClient: .chrome, generation: 1, sentAtMs: 1, type: type, payload: payload)
    }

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

    private let savedPayload: [String: JSONValue] = [
        "draftId": .string("d1"),
        "name": .string("  Morning triage "),
        "recognizedWorkflowId": .string("wf_005"),
        "createdAtMs": .int(10),
        "steps": .array([
            .object(["kind": .string("visit"), "site": .string("Linear"), "place": .string("Linear issue")]),
            .object(["kind": .string("switch-tab"), "site": .string("Claude"), "place": .string("Claude chat")])
        ])
    ]

    @Test("activity_sync reaches the UI and stale revisions are ignored")
    func activityIsRevisioned() async throws {
        let (server, _, log, dir) = try makeServer()
        defer { try? FileManager.default.removeItem(at: dir) }
        await server.setUIEventHandler { await log.append($0) }

        _ = await server.handleEnvelope(envelope(.activitySync, activity(revision: 2)))
        _ = await server.handleEnvelope(envelope(.activitySync, activity(revision: 1)))
        _ = await server.handleEnvelope(envelope(.activitySync, activity(revision: 3)))
        #expect(await log.activityRevisions == [2, 3])

        // A new Chrome session (hello) restarts revisions from zero.
        _ = await server.handleEnvelope(envelope(.hello, [:]))
        _ = await server.handleEnvelope(envelope(.activitySync, activity(revision: 1)))
        #expect(await log.activityRevisions == [2, 3, 1])
    }

    @Test("activity_sync over the size limits is rejected")
    func activityOutOfBoundsRejected() async throws {
        let (server, _, log, dir) = try makeServer()
        defer { try? FileManager.default.removeItem(at: dir) }
        await server.setUIEventHandler { await log.append($0) }
        let tooMany = (0..<9).map { "Site \($0)" }
        _ = await server.handleEnvelope(envelope(.activitySync, activity(revision: 1, sites: tooMany)))
        _ = await server.handleEnvelope(envelope(.activitySync, ["revision": .string("nope")]))
        #expect(await log.activityRevisions.isEmpty)
    }

    @Test("workflow_saved lands in the library once and is acknowledged")
    func savedWorkflowIsStoredIdempotently() async throws {
        let (server, store, _, dir) = try makeServer()
        defer { try? FileManager.default.removeItem(at: dir) }

        let ack = await server.handleEnvelope(envelope(.workflowSaved, savedPayload))
        #expect(ack?.type == .workflowAck)
        #expect(ack?.payload["draftId"] == .string("d1"))
        #expect(ack?.payload["status"] == .string("saved"))

        // The outbox resends after a reconnect; the library must not grow.
        _ = await server.handleEnvelope(envelope(.workflowSaved, savedPayload))
        let workflows = try await store.listWorkflows()
        #expect(workflows.count == 1)
        #expect(workflows.first?.name == "Morning triage")
        #expect(workflows.first?.steps.map(\.purpose) == ["Linear issue", "Claude chat"])
        #expect(workflows.first?.steps.allSatisfy { $0.riskLevel == .read } == true)
    }

    @Test("a malformed saved workflow is refused, not stored")
    func malformedWorkflowRejected() async throws {
        let (server, store, _, dir) = try makeServer()
        defer { try? FileManager.default.removeItem(at: dir) }
        var bad = savedPayload
        bad["steps"] = .array([])
        let ack = await server.handleEnvelope(envelope(.workflowSaved, bad))
        #expect(ack?.payload["status"] == .string("rejected"))
        #expect(try await store.listWorkflows().isEmpty)
    }
}
