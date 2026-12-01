import ButlerCore
@testable import ButlerMacHostKit
import CryptoKit
import Darwin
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
            typedPayload: .hello(HelloPayload(client: .chromeExtension))
        )

        let encoded = try NativeMessagingFraming.encode(hello)
        #expect(encoded.count > 4)

        let ack = await server.handleEnvelope(hello)
        #expect(ack?.type == .helloAck)
        #expect(ack?.inReplyTo == "msg_1")
        #expect(ack?.payload["enabled"] == .bool(true))
        #expect(ack?.payload["learningEnabled"] == .bool(false))

        // context_event with Chrome captured meeting note -> returns candidate_offer
        let contextEvt = BridgeEnvelope(
            msgId: "msg_2",
            sourceClient: .chrome,
            generation: 2,
            sentAtMs: 1_700_000_001_000,
            typedPayload: .contextEvent(
                ContextEventPayload(
                    rootKey: "chrome",
                    contextKey: "notion-meeting",
                    origin: "https://www.notion.so",
                    normalizedPath: "/meeting-1",
                    domVersion: 1,
                    isFocused: true,
                    selectionText: "Client call — December 1\nWe agreed to use a phased rollout."
                )
            )
        )
        let offer = await server.handleEnvelope(contextEvt)
        #expect(offer?.type == .candidateOffer)
        #expect(offer?.inReplyTo == "msg_2")
        #expect(offer?.payload["allowedAction"] == .string("open-workflow-console"))

        let openDecision = BridgeEnvelope(
            msgId: "msg_3",
            sourceClient: .chrome,
            generation: 2,
            sentAtMs: 1_700_000_002_000,
            typedPayload: .previewDecision(PreviewDecisionPayload(choice: .open))
        )
        let result = await server.handleEnvelope(openDecision)
        #expect(result?.type == .actionResult)
        #expect(result?.butlerInitiated == true)
        #expect(result?.payload["status"] == .string("opened"))
    }

    @Test("Projects connector supports appendPageContent and rollback restoration")
    func projectsAppendAndRollbackRestoration() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("butler-rollback-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = try EncryptedStore(directoryURL: tempDir, encryptionKey: SymmetricKey(size: .bits256))
        let db = LocalProjectsDatabaseConnector(store: store)
        try await db.seedCanonicalFixtureIfEmpty(nowISO: "2026-12-01T12:00:00Z")
        _ = try await db.describeSchema()

        let appended = try await db.appendPageContent(
            recordID: "proj_q3_onboarding",
            content: "Verify sandboxed Xcode build",
            idempotencyKey: "task_r:proj_q3_onboarding:append"
        )
        #expect(appended.updated.actionItems == ["Verify sandboxed Xcode build"])
        #expect(appended.rollbackSnapshot.actionItems == nil)

        let restored = try await db.rollbackLatestWrite(recordID: "proj_q3_onboarding")
        #expect(restored?.actionItems == nil)
    }

    @Test("ButlerConsoleViewModel runs gated vertical and preserves default-off learning")
    @MainActor
    func viewModelRunsGatedVerticalAndDefaultOffLearning() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("butler-vm-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let clock = SystemClock()
        let controller = Controller(clock: clock)
        let keychain = KeychainService(service: "com.metacogna.butler.vmtests.\(UUID().uuidString)")
        let store = try EncryptedStore(directoryURL: tempDir, encryptionKey: SymmetricKey(size: .bits256))
        let notes = LocalMarkdownNotesConnector()
        let db = LocalProjectsDatabaseConnector(store: store)

        let vm = ButlerConsoleViewModel(
            controller: controller,
            store: store,
            keychain: keychain,
            notesConnector: notes,
            projectsDB: db
        )
        await vm.bootstrap()
        await vm.preparePlan()
        await vm.runReadStepsAndBuildDiff()

        #expect(vm.proposedRecord?.project == "Q3 customer onboarding")
        #expect(vm.fieldDiffs.count == 8)

        await vm.approveAndCommitWrite()
        let runs = try await store.listRuns()
        let calls = try await store.findToolCall(idempotencyKey: "")
        _ = calls
        #expect(runs.count == 1)
        #expect(runs.first?.status == .completed)
        #expect(try await store.listLearningSignals().isEmpty) // Learning is default OFF

        await vm.rollbackProjectRecord(id: "proj_q3_onboarding")
        let afterRollback = try await db.readPage(recordID: "proj_q3_onboarding")
        #expect(afterRollback?.status == "Not started")
    }

    @Test("BridgeServerActor serves live 0600 AF_UNIX socket with UID verification and framed replies")
    func bridgeServerLiveUnixSocketRoundTrip() async throws {
        let tempDir = URL(fileURLWithPath: "/tmp/btlr-\(UUID().uuidString.prefix(8))")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let sockURL = tempDir.appendingPathComponent("bridge.sock")

        let controller = Controller(clock: SystemClock())
        let keychain = KeychainService(service: "com.metacogna.butler.socktests.\(UUID().uuidString)")
        let server = BridgeServerActor(socketURL: sockURL, controller: controller, consentStore: keychain)

        try await server.start()
        defer {
            Task { await server.stop() }
        }

        let attrs = try FileManager.default.attributesOfItem(atPath: sockURL.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        #expect((perms & 0o077) == 0)

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        #expect(fd >= 0)
        defer { Darwin.close(fd) }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(sockURL.path.utf8CString)
        withUnsafeMutableBytes(of: &addr.sun_path) { dest in
            bytes.withUnsafeBytes { src in
                dest.copyMemory(from: src)
            }
        }
        let connectRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        #expect(connectRes == 0)

        let hello = BridgeEnvelope(
            msgId: "live_1",
            sourceClient: .chrome,
            generation: 1,
            sentAtMs: 1_700_000_000_000,
            typedPayload: .hello(HelloPayload(client: .chromeExtension))
        )
        try NativeMessagingFraming.writeFrame(hello, to: fd)
        let reply = try NativeMessagingFraming.readFrame(from: fd)
        #expect(reply?.type == .helloAck)
        #expect(reply?.payload["enabled"] == .bool(true))
    }
}
