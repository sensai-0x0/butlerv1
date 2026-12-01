import ButlerCore
@testable import ButlerMacHost
import CryptoKit
import Foundation
import Testing

@Suite("ButlerMacHost Security, EncryptedStore & Bridge Tests")
struct ButlerMacHostTests {
    @Test("SafeValidator enforces canonical realpath containment and allow-listed URLs")
    func safeValidatorEnforcesCanonicalRootContainmentAndHTTPS() throws {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("butler-safe-\(UUID().uuidString)")
        let outsideDir = FileManager.default.temporaryDirectory.appendingPathComponent("butler-outside-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: tempRoot)
            try? FileManager.default.removeItem(at: outsideDir)
        }

        let insideFile = tempRoot.appendingPathComponent("note.md")
        let outsideFile = outsideDir.appendingPathComponent("secret.md")
        try "hello".write(to: insideFile, atomically: true, encoding: .utf8)
        try "secret".write(to: outsideFile, atomically: true, encoding: .utf8)

        let symlinkEscape = tempRoot.appendingPathComponent("escape.md")
        try FileManager.default.createSymbolicLink(at: symlinkEscape, withDestinationURL: outsideFile)

        let validator = SafeValidator()
        let verified = try validator.validateFilePath(insideFile.path, within: [tempRoot.path])
        #expect(verified.hasSuffix("note.md"))

        #expect(throws: SafeValidator.ValidationError.traversalDetected) {
            try validator.validateFilePath("\(tempRoot.path)/../secret.md", within: [tempRoot.path])
        }
        #expect(throws: SafeValidator.ValidationError.outsideAuthorizedRoots) {
            try validator.validateFilePath(symlinkEscape.path, within: [tempRoot.path])
        }
        #expect(throws: SafeValidator.ValidationError.outsideAuthorizedRoots) {
            try validator.validateFilePath(outsideFile.path, within: [tempRoot.path])
        }

        _ = try validator.validateURL("https://www.notion.so/project")
        _ = try validator.validateURL("http://localhost:3000")
        #expect(throws: SafeValidator.ValidationError.invalidURLScheme) {
            try validator.validateURL("file:///etc/passwd")
        }
        #expect(throws: SafeValidator.ValidationError.invalidURLScheme) {
            try validator.validateURL("javascript:alert(1)")
        }
    }

    @Test("EncryptedStore and LocalProjectsDatabaseConnector enforce describe_schema and snapshots")
    func encryptedStoreAndProjectsConnectorEndToEnd() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("butler-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let key = SymmetricKey(size: .bits256)
        let store = try EncryptedStore(directoryURL: tempDir, encryptionKey: key)
        let db = LocalProjectsDatabaseConnector(store: store)

        try await db.seedCanonicalFixtureIfEmpty(nowISO: "2026-12-01T12:00:00Z")

        let dummy = ProjectsRecord(project: "Q3 customer onboarding", status: "In progress", sourceNote: "dec1", lastUpdated: "2026-12-01T12:00:00Z")
        await #expect(throws: LocalProjectsDatabaseConnector.DatabaseError.schemaNotInspected) {
            _ = try await db.updatePageProperties(recordID: "proj_q3_onboarding", record: dummy, idempotencyKey: "k1")
        }

        let schema = try await db.describeSchema()
        let llm = MockLLMClient()
        let noteText = """
        Client call — December 1
        We agreed to use a phased rollout for onboarding.
        Ana owns the rollout plan.
        The vendor API access is still pending.
        Next milestone is December 15.
        We need to update the project tracker and schedule a follow-up.
        """
        let extraction = try await llm.extractStructuredFacts(noteText: noteText, sourceID: "Client-call-Dec-1.md")
        #expect(extraction.hasCompleteSourceTraceability)

        let existing = try await db.queryRecords(matchingProject: "Q3 customer onboarding").first
        let diff = try WorkflowPlanner.buildFieldDiff(
            extraction: extraction,
            sourceNoteRef: "fixture://Client-call-Dec-1.md",
            existingRecord: existing,
            liveSchema: schema,
            timestampISO: "2026-12-01T12:05:00Z"
        )
        let updateResult = try await db.updatePageProperties(
            recordID: "proj_q3_onboarding",
            record: diff.proposedRecord,
            idempotencyKey: "task_dec1:proj_q3_onboarding:update"
        )
        #expect(updateResult.rollbackSnapshot.status == "Not started")
        #expect(updateResult.updated.status == "In progress")
        #expect(updateResult.updated.owner == "Ana")
        #expect(updateResult.updated.actionItems?.count == 3)
    }

    @Test("NativeMessagingFraming and BridgeServerActor handle hello -> hello_ack")
    func nativeMessagingFrameCodecAndBridgeHelloAck() async throws {
        let controller = Controller(clock: SystemClock())
        let keychain = KeychainService(service: "com.metacogna.butler.tests.\(UUID().uuidString)")
        let server = BridgeServerActor(controller: controller, consentStore: keychain)

        let hello = BridgeEnvelope(
            msgId: "msg_1",
            sourceClient: .chrome,
            generation: 1,
            sentAtMs: 1_700_000_000_000,
            type: .hello,
            payload: [:]
        )

        let encoded = try NativeMessagingFraming.encode(hello)
        #expect(encoded.count > 4)

        let ack = await server.handleEnvelope(hello)
        #expect(ack?.type == .helloAck)
        #expect(ack?.payload["enabled"] == .bool(true))
        #expect(ack?.payload["learningEnabled"] == .bool(false))
    }
}
