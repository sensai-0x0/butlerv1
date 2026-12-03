import ButlerCore
@testable import ButlerIntelligenceHost
@testable import ButlerMacHostKit
import CryptoKit
import Foundation
import Testing

/// S7 end to end against the real Supervisor: two failing sessions → a substantiated finding → a proposal that
/// passed its replay experiment → approved with (stubbed) authentication and a Keychain-signed decision → promoted
/// onto the runtime → rolled back. Nothing reaches the runtime without the approval the Supervisor verified.
private struct StubAuthenticator: ApprovalAuthenticator {
    func authenticate(reason: String) async throws -> SupervisorAuthReference { .testStub }
}

@MainActor
private final class RecordingRuntime: BundleRuntime {
    var bundles: [URL?] = []
    let defaultVersion: String?
    var activeBundleVersion: String?
    init(defaultVersion: String?) {
        self.defaultVersion = defaultVersion
        activeBundleVersion = defaultVersion
    }
    /// Like the runtime: the default when no file is given, otherwise the file's version.
    func useBundle(_ url: URL?) async throws {
        bundles.append(url)
        activeBundleVersion = url.map { $0.deletingPathExtension().lastPathComponent } ?? defaultVersion
    }
}

private final class Box<T>: @unchecked Sendable { var value: T?; init() {} }

@MainActor
@Suite(.serialized, .enabled(if: RuntimeLaunchConfiguration.locateUV() != nil, "uv is not installed"))
struct SupervisorGovernorTests {
    static let package = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("intelligence/supervisor")
    static let uncited = """
    {"v": 1, "memoryTiersQueried": ["semantic"], "memoryTiersReturned": {"semantic": 2}, "memoryTiersCited": [],
     "missing": ["none"], "citationCoverage": "none", "cardStatus": "ok", "lessonOutcome": "none"}
    """

    func failingSession(_ feed: SupervisorFeed, _ session: String) throws -> [SupervisorEvent] {
        try (1...2).flatMap { n -> [SupervisorEvent] in
            var trace = RuntimeCallTrace(
                method: "stream", profile: "chat.default", requestId: "\(session)-r\(n)", sessionId: session,
                provider: "anthropic", model: "claude-haiku-5-5", tier: "fast", promptVersion: "chat-v1", toolRounds: 0,
                sourceCount: 2, contextRefCount: 0, inputTokens: 10, outputTokens: 5, costMicrosUSD: nil, latencyMs: 300,
                firstEventMs: 80, outcome: .ok, errorCode: nil)
            trace.reflection = try JSONDecoder().decode(RuntimeTurnReflection.self, from: Data(Self.uncited.utf8))
            return try feed.factory.events(for: trace)
        }
    }

    @Test func approvePromoteAndRollBack() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("butler-s7-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try EncryptedStore(directoryURL: dir.appendingPathComponent("app"), encryptionKey: SymmetricKey(size: .bits256))
        let keychain = KeychainService(service: "com.metacogna.butler.s7tests.\(UUID().uuidString)")
        let signingKey = Curve25519.Signing.PrivateKey()
        try await keychain.saveSecret(signingKey.rawRepresentation.base64EncodedString(), account: "butler.supervisor.approval")
        defer { Task { try? await keychain.deleteSecret(account: "butler.supervisor.approval") } }

        let governorBox = Box<SupervisorGovernor>()
        let config = RuntimeLaunchConfiguration(
            executableURL: RuntimeLaunchConfiguration.locateUV()!,
            arguments: ["run", "--project", Self.package.path, "--locked", "--quiet", "butler-supervisor-serve",
                        "--dir", dir.appendingPathComponent("supervisor").path],
            workingDirectory: dir.appendingPathComponent("cwd"), hostVersion: "test", helloTimeout: .seconds(120))
        let handle = try FoundationRuntimeLauncher().launch(config)
        let client = SupervisorClient(transport: handle.transport, hostHandler: { method, params in
            if method == "host.model.generate" {
                let empty = ["observations", "outcomes", "failures", "corrections", "uncertainties", "candidate_lessons"]
                return .success(["output": .object(Dictionary(uniqueKeysWithValues: empty.map { ($0, JSONValue.array([])) })),
                                 "model": .string("fake-standard"), "model_tier": .string("standard"),
                                 "input_tokens": .int(1), "output_tokens": .int(1)])
            }
            guard let governor = governorBox.value else { return .failure(.init(code: .notAllowed, message: "no governor")) }
            return await governor.handle(method: method, params: params)
        })
        await client.start()
        _ = try await client.hello(storeKey: Data(repeating: 4, count: 32),
                                   approvalPublicKey: signingKey.publicKey.rawRepresentation,
                                   workspaceID: store.supervisorWorkspaceID, mode: "experiment",
                                   policySHA256: String(repeating: "0", count: 64), hostVersion: "test")

        let feed = SupervisorFeed(store: store, toggle: SupervisorSwitch())
        for session in ["s7-a", "s7-b"] {
            _ = try await client.ingest(try failingSession(feed, session))
            #expect(try await client.reflect(session: store.supervisorRef("sess", session)) != .deferred("mode"))
        }

        let defaults = UserDefaults(suiteName: "butler.s7.\(UUID().uuidString)")!
        let bundles = dir.appendingPathComponent("bundles")
        func makeGovernor(running: String?) -> (SupervisorGovernor, RecordingRuntime) {
            let runtime = RecordingRuntime(defaultVersion: running)
            return (SupervisorGovernor(store: store, keychain: keychain, runtime: runtime,
                                       authenticator: StubAuthenticator(), bundleDirectory: bundles,
                                       defaults: defaults, client: { client }), runtime)
        }
        let probe = makeGovernor(running: nil).0
        await probe.refresh()
        #expect(probe.pending.count == 1)
        let detail = try await probe.detail(try #require(probe.pending.first).id)
        #expect(detail.isBundle && detail.passedExperiment != nil)
        let baseline = try #require(detail.baselineBundleVersion)

        // Swift's own checks, before Touch ID: it must know what it runs, the proposal must start from that, and the
        // candidate must be exactly that bundle with the changes the sheet shows.
        await #expect(throws: SupervisorGovernor.Failure.runtimeNotReady) {
            try await probe.decide(detail, decision: "approved")
        }
        await #expect(throws: SupervisorGovernor.Failure.draftedForAnotherSetup) {
            let (elsewhere, held) = makeGovernor(running: String(repeating: "c", count: 64))
            defer { withExtendedLifetime(held) {} }  // the governor holds its runtime weakly
            try await elsewhere.decide(detail, decision: "approved")
        }
        let (governor, runtime) = makeGovernor(running: baseline)
        var shown = try await client.call("supervisor.proposal.show", params: ["proposal_id": .string(detail.id)])
        guard case .object(var proposal)? = shown["proposal"], case .array(let changes)? = proposal["proposed_changes"] else {
            Issue.record("no changes")
            return
        }
        proposal["proposed_changes"] = .array(changes.map { change in
            guard case .object(var c) = change else { return change }
            c["value"] = .int(9)  // the sheet would show 9; the candidate bundle holds something else
            return .object(c)
        })
        shown["proposal"] = .object(proposal)
        let forged = try #require(SupervisorProposalDetail(shown))
        await #expect(throws: SupervisorGovernor.Failure.candidateDoesNotMatch) {
            try await governor.decide(forged, decision: "approved")
        }
        #expect(runtime.bundles.isEmpty)  // nothing ran before every check passed
        governorBox.value = governor

        #expect(try await governor.decide(detail, decision: "approved", rationale: "Fewer, better sources.") == "monitoring")
        let candidate = try #require(detail.candidateBundleVersion)
        #expect(runtime.bundles.last == bundles.appendingPathComponent("\(candidate).json"))
        let attributes = try FileManager.default.attributesOfItem(atPath: bundles.appendingPathComponent("\(candidate).json").path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        #expect(governor.active?.deployedVersion == candidate && governor.runningBundle?.lastPathComponent == "\(candidate).json")

        let refused = await governor.handle(method: "host.rollback.request", params: ["deployment_id": .string("dep-other")])
        #expect(refused == .success(["status": .string("refused")]))

        // The Supervisor is switched off: the change can still be undone, and the Supervisor hears of it later.
        governor.client = { nil }
        try await governor.rollBack(trigger: "manual")
        #expect(runtime.bundles.last == .some(nil))  // the built-in default it really ran, never Supervisor-named bytes
        #expect(runtime.activeBundleVersion == baseline)
        #expect(governor.active == nil && governor.hasUnreportedRollback)
        #expect(try await client.proposal(id: detail.id).status == "monitoring")
        governor.client = { client }
        await governor.refresh()
        #expect(!governor.hasUnreportedRollback)
        #expect(try await client.proposal(id: detail.id).status == "rolled_back")
        await #expect(throws: SupervisorGovernor.Failure.nothingToRollBack) { try await governor.rollBack(trigger: "manual") }

        await client.shutdown()
        #expect(await handle.waitForExit() == 0)
    }

    @Test func refusesWithoutATestOrForRepoChanges() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("butler-s7u-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try EncryptedStore(directoryURL: dir, encryptionKey: SymmetricKey(size: .bits256))
        let transport = InMemoryGovernorTransport()
        let client = SupervisorClient(transport: transport)
        let governor = SupervisorGovernor(store: store, keychain: KeychainService(service: "com.metacogna.butler.s7u"),
                                          runtime: nil, authenticator: StubAuthenticator(),
                                          defaults: UserDefaults(suiteName: "butler.s7u.\(UUID().uuidString)")!,
                                          client: { client })
        func detail(_ approvalClass: String, experiments: [JSONValue] = []) -> SupervisorProposalDetail {
            SupervisorProposalDetail(["proposal": .object([
                "proposal_id": .string("prp-x"), "version": .int(1), "title": .string("t"), "problem_statement": .string("p"),
                "approval_class": .string(approvalClass), "status": .string("awaiting_approval"),
                "proposed_diff_hash": .string(String(repeating: "a", count: 64)), "rollback_plan": .string("r"),
                "confidence": .double(0.5)]), "experiments": .array(experiments)])!
        }
        await #expect(throws: SupervisorGovernor.Failure.noPassingExperiment) {
            try await governor.decide(detail("bundle.low"), decision: "approved")
        }
        await #expect(throws: SupervisorGovernor.Failure.repoProposal) {
            try await governor.decide(detail("repo"), decision: "approved")
        }
        let approval = await governor.handle(method: "host.approval.request", params: [:])
        #expect(approval == .success(["status": .string("shown")]) && governor.reviewRequests == 1)
        #expect(governor.reviewAsked)  // the visible cue stays up until the person looks
    }
}

/// A transport that never answers: these refusals must happen before anything is sent.
private final class InMemoryGovernorTransport: RuntimeTransport, @unchecked Sendable {
    let inbound: AsyncThrowingStream<Data, Error>
    init() { inbound = AsyncThrowingStream { _ in } }
    func send(_ body: Data) async throws {}
    func close() async {}
}
