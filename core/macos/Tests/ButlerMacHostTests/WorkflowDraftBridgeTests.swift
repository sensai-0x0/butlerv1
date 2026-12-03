import ButlerCore
@testable import ButlerMacHostKit
import CryptoKit
import Darwin
import Foundation
import Testing

/// Contract and behaviour for `workflow_draft` / `workflow_draft_ack`
/// (shared/bridge/payloads/WorkflowDraft*.schema.json, shared/bridge/README.md rule 4).

private let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent() // ButlerMacHostTests
    .deletingLastPathComponent() // Tests
    .deletingLastPathComponent() // macos
    .deletingLastPathComponent() // core
    .deletingLastPathComponent() // repo root
private let fixturesRoot = repoRoot.appendingPathComponent("shared/bridge/fixtures")

private func fixtureFiles(_ set: String, _ kind: String) throws -> [URL] {
    try FileManager.default
        .contentsOfDirectory(at: fixturesRoot.appendingPathComponent(set).appendingPathComponent(kind), includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "json" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
}

/// Records drafts; optionally fails to prove `storage_failed`.
private actor FakeDraftSink: WorkflowDraftSink {
    private(set) var saved: [WorkflowDraft] = []
    private let fails: Bool

    init(fails: Bool = false) { self.fails = fails }

    func saveWorkflowDraft(_ draft: WorkflowDraft) async throws {
        if fails { throw CocoaError(.fileWriteUnknown) }
        saved.append(draft)
    }
}

private func ack(of reply: BridgeEnvelope?) -> WorkflowDraftAck? {
    guard case let .workflowDraftAck(ack)? = reply?.typedPayload else { return nil }
    return ack
}

@Suite("workflow_draft payload fixtures (shared with Zod)")
struct WorkflowDraftFixtureTests {
    @Test("valid drafts decode; every invalid draft is rejected")
    func drafts() throws {
        let valid = try fixtureFiles("workflow-draft", "valid")
        let invalid = try fixtureFiles("workflow-draft", "invalid")
        #expect(valid.count == 3)
        #expect(invalid.count == 10)
        for file in valid {
            #expect(throws: Never.self, "\(file.lastPathComponent)") {
                _ = try JSONDecoder().decode(WorkflowDraft.self, from: Data(contentsOf: file))
            }
        }
        for file in invalid {
            #expect((try? JSONDecoder().decode(WorkflowDraft.self, from: Data(contentsOf: file))) == nil,
                    "\(file.lastPathComponent) must not decode")
        }
    }

    @Test("valid acks decode; every invalid ack is rejected")
    func acks() throws {
        for file in try fixtureFiles("workflow-draft-ack", "valid") {
            #expect(throws: Never.self, "\(file.lastPathComponent)") {
                _ = try JSONDecoder().decode(WorkflowDraftAck.self, from: Data(contentsOf: file))
            }
        }
        let invalid = try fixtureFiles("workflow-draft-ack", "invalid")
        #expect(invalid.count == 4)
        for file in invalid {
            #expect((try? JSONDecoder().decode(WorkflowDraftAck.self, from: Data(contentsOf: file))) == nil,
                    "\(file.lastPathComponent) must not decode")
        }
    }

    @Test("a decoded draft re-encodes path as an explicit null, as the schema requires")
    func nullPathRoundTrip() throws {
        let file = fixturesRoot.appendingPathComponent("workflow-draft/valid/full.json")
        let draft = try JSONDecoder().decode(WorkflowDraft.self, from: Data(contentsOf: file))
        let json = try #require(String(data: JSONEncoder().encode(draft), encoding: .utf8))
        #expect(json.contains("\"path\":null"))
    }
}

@Suite("workflow_draft server behaviour (bridge README rule 4)")
struct WorkflowDraftServerTests {
    private func server(sink: WorkflowDraftSink?, enabled: Bool = true) async -> BridgeServerActor {
        let controller = Controller(clock: SystemClock())
        await controller.setEnabled(enabled)
        return BridgeServerActor(controller: controller, consentStore: FakeConsentStore(), draftSink: sink)
    }

    @Test("an accepted draft is stored and acknowledged with its id")
    func accepted() async throws {
        let sink = FakeDraftSink()
        let reply = await server(sink: sink).handleEnvelope(makeEnvelope(.workflowDraft))
        #expect(reply?.type == .workflowDraftAck)
        #expect(reply?.sourceClient == .macos)
        #expect(ack(of: reply) == .accepted("draft_1"))
        #expect(await sink.saved.map(\.draftId) == ["draft_1"])
    }

    @Test("paused Butler rejects with a retryable reason and stores nothing")
    func paused() async throws {
        let sink = FakeDraftSink()
        let reply = await server(sink: sink, enabled: false).handleEnvelope(makeEnvelope(.workflowDraft))
        #expect(ack(of: reply) == .rejected("draft_1", .paused))
        #expect(ack(of: reply)?.reason?.retryable == true)
        #expect(await sink.saved.isEmpty)
    }

    @Test("no storage, or failing storage, rejects with storage_failed")
    func storageFailed() async throws {
        let noSink = await server(sink: nil).handleEnvelope(makeEnvelope(.workflowDraft))
        #expect(ack(of: noSink) == .rejected("draft_1", .storageFailed))
        let failing = await server(sink: FakeDraftSink(fails: true)).handleEnvelope(makeEnvelope(.workflowDraft))
        #expect(ack(of: failing) == .rejected("draft_1", .storageFailed))
    }

    @Test("only Chrome may send drafts")
    func wrongSender() async throws {
        var envelope = makeEnvelope(.workflowDraft)
        envelope.sourceClient = .vscode
        let sink = FakeDraftSink()
        #expect(await server(sink: sink).handleEnvelope(envelope) == nil)
        #expect(await sink.saved.isEmpty)
    }

    @Test("a resent draft replaces the stored copy instead of duplicating it")
    func resendIsIdempotent() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("butler-drafts-\(UUID().uuidString)")
        let store = try EncryptedStore(directoryURL: dir, encryptionKey: SymmetricKey(size: .bits256))
        let server = await server(sink: store)
        _ = await server.handleEnvelope(makeEnvelope(.workflowDraft))
        let second = await server.handleEnvelope(makeEnvelope(.workflowDraft, msgId: "t_resend"))
        #expect(ack(of: second) == .accepted("draft_1"))
        #expect(try await store.listWorkflowDrafts().count == 1)
    }
}

@Suite("Malformed workflow_draft is answered, not dropped")
struct MalformedDraftTests {
    private func body(_ name: String) throws -> Data {
        try Data(contentsOf: fixturesRoot.appendingPathComponent("invalid-payload").appendingPathComponent(name))
    }

    @Test("the probe finds the draft id in a Chrome workflow_draft whose payload broke the schema")
    func probeFindsID() throws {
        #expect(MalformedDraftProbe.draftId(in: try body("workflow_draft_extra_field.json")) == "fx_draft_1")
        #expect(MalformedDraftProbe.draftId(in: try body("workflow_draft_wrong_type.json")) == "fx_draft_1")
        #expect(MalformedDraftProbe.draftId(in: try body("workflow_draft_missing_field.json")) == "fx_draft_1")
    }

    @Test("the probe ignores other types, other senders, and unusable ids")
    func probeIgnores() throws {
        #expect(MalformedDraftProbe.draftId(in: try body("workflow_draft_ack_extra_field.json")) == nil)
        #expect(MalformedDraftProbe.draftId(in: try body("hello_wrong_type.json")) == nil)

        var object = try #require(try JSONSerialization.jsonObject(with: try body("workflow_draft_extra_field.json")) as? [String: Any])
        object["sourceClient"] = "macos"
        #expect(MalformedDraftProbe.draftId(in: try JSONSerialization.data(withJSONObject: object)) == nil)

        object["sourceClient"] = "chrome"
        var payload = try #require(object["payload"] as? [String: Any])
        payload["draftId"] = String(repeating: "x", count: 65)
        object["payload"] = payload
        #expect(MalformedDraftProbe.draftId(in: try JSONSerialization.data(withJSONObject: object)) == nil)
        #expect(MalformedDraftProbe.draftId(in: Data("not json".utf8)) == nil)
    }

    @Test("over the socket, a malformed draft gets invalid_payload and the stream stays usable")
    func socketRoundTrip() async throws {
        let dir = URL(fileURLWithPath: "/tmp/btlr-\(UUID().uuidString.prefix(8))")
        let sock = dir.appendingPathComponent("bridge.sock")
        let server = BridgeServerActor(
            socketURL: sock, controller: Controller(clock: SystemClock()),
            consentStore: FakeConsentStore(), draftSink: FakeDraftSink()
        )
        try await server.start()
        defer {
            Task { await server.stop() }
            try? FileManager.default.removeItem(at: dir)
        }
        let fd = connectUnixSocket(path: sock.path)
        try #require(fd >= 0)
        defer { Darwin.close(fd) }
        setReadTimeout(fd, ms: 2_000)

        let frame = try body("workflow_draft_extra_field.json")
        var length = UInt32(frame.count).littleEndian
        let header = withUnsafeBytes(of: &length) { Data($0) }
        let bytes = header + frame
        _ = bytes.withUnsafeBytes { write(fd, $0.baseAddress, bytes.count) }

        let reply = try NativeMessagingFraming.readFrame(from: fd)
        #expect(reply?.type == .workflowDraftAck)
        #expect(ack(of: reply) == .rejected("fx_draft_1", .invalidPayload))
        #expect(ack(of: reply)?.reason?.retryable == false)

        try NativeMessagingFraming.writeFrame(makeEnvelope(.hello), to: fd)
        #expect(try NativeMessagingFraming.readFrame(from: fd)?.type == .helloAck)
    }
}
