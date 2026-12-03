import ButlerCore
@testable import ButlerIntelligenceHost
@testable import ButlerMacHostKit
import CryptoKit
import Foundation
import Testing

/// Supervisor S4 on the Mac side: the sealed outbox, the recorder's same-transaction write, the policy pin, and the
/// controller end to end against the real Python Supervisor.
private actor ConsentFlag: CloudInferenceConsentStore {
    var enabled: Bool
    init(_ enabled: Bool) { self.enabled = enabled }
    func cloudInferenceConsent() async -> CloudInferenceConsentState {
        CloudInferenceConsentState(enabled: enabled, generation: 1)
    }
}

private func makeStore() throws -> (EncryptedStore, URL) {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("butler-supervisor-\(UUID().uuidString)")
    return (try EncryptedStore(directoryURL: dir, encryptionKey: SymmetricKey(size: .bits256)), dir)
}

private let trace = RuntimeCallTrace(
    method: "stream", profile: "chat.default", requestId: "r1", sessionId: "s1", provider: "anthropic",
    model: "claude-haiku-5-5", tier: "fast", promptVersion: "chat-v1", toolRounds: 0, sourceCount: 0, contextRefCount: 0,
    inputTokens: 10, outputTokens: 5, costMicrosUSD: nil, latencyMs: 300, firstEventMs: 80, outcome: .ok, errorCode: nil)

@Suite struct SupervisorOutboxTests {
    @Test func enqueueDeferDeliver() async throws {
        let (store, dir) = try makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let feed = SupervisorFeed(store: store, toggle: SupervisorSwitch())
        let events = try feed.factory.events(for: trace)
        try await store.enqueueSupervisorEvents(events + events, nowMs: 1_000)  // the same event twice is kept once
        #expect(try await store.supervisorOutboxCount() == events.count)
        let due = try await store.pendingSupervisorEvents(nowMs: 1_000)
        #expect(due.map(\.event) == events)
        try await store.deferSupervisorEvents(due.map(\.seq), untilMs: 5_000)
        #expect(try await store.pendingSupervisorEvents(nowMs: 4_999).isEmpty)
        let retried = try await store.pendingSupervisorEvents(nowMs: 5_000)
        #expect(retried.first?.attempts == 1)
        try await store.markSupervisorEventsDelivered(retried.map(\.seq))
        #expect(try await store.supervisorOutboxCount() == 0)
    }

    @Test func referencesAreStableAndKeyed() throws {
        let (store, dir) = try makeStore()
        let (other, otherDir) = try makeStore()
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: otherDir)
        }
        #expect(store.supervisorRef("sess", "a") == store.supervisorRef("sess", "a"))
        #expect(store.supervisorRef("sess", "a") != store.supervisorRef("sess", "b"))
        #expect(store.supervisorRef("sess", "a") != other.supervisorRef("sess", "a"))  // per-installation key
        #expect(!store.supervisorRef("sess", "a").contains("a-"))
    }

    @Test func recorderFeedsTheOutboxOnlyWhenOn() async throws {
        let (store, dir) = try makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let toggle = SupervisorSwitch()
        let recorder = RuntimeTraceRecorder(store: store, supervisor: SupervisorFeed(store: store, toggle: toggle))
        await recorder.record(trace)
        #expect(try await store.supervisorOutboxCount() == 0)
        toggle.set(true)
        await recorder.record(trace)
        #expect(try await store.supervisorOutboxCount() == 1)
        #expect(try await store.listTelemetryEvents(category: RuntimeTraceRecorder.category).count == 2)
    }

    @Test func pinnedPolicyMatchesTheRepository() throws {
        let policy = URL(fileURLWithPath: #filePath)  // …/core/macos/Tests/ButlerMacHostTests/<file>
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("docs/supervisor/policy.json")
        let digest = SHA256.hash(data: try Data(contentsOf: policy)).map { String(format: "%02x", $0) }.joined()
        #expect(digest == SupervisorPolicy.pinnedSHA256, "policy.json changed: a person must re-pin SupervisorPolicy")
    }
}

@MainActor
@Suite(.serialized, .enabled(if: RuntimeLaunchConfiguration.locateUV() != nil, "uv is not installed"))
struct SupervisorControllerTests {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    func controller(store: EncryptedStore, dir: URL, consent: Bool, keychain: KeychainService) -> SupervisorController {
        let package = Self.root.appendingPathComponent("core/intelligence/supervisor")
        let policy = Self.root.appendingPathComponent("docs/supervisor/policy.json")
        let config = RuntimeLaunchConfiguration(
            executableURL: RuntimeLaunchConfiguration.locateUV()!,
            arguments: ["run", "--project", package.path, "--locked", "--quiet", "butler-supervisor-serve",
                        "--dir", dir.appendingPathComponent("supervisor").path, "--policy", policy.path],
            workingDirectory: dir.appendingPathComponent("cwd"), hostVersion: "test", helloTimeout: .seconds(120))
        let defaults = UserDefaults(suiteName: "butler.supervisor.tests.\(UUID().uuidString)")!
        return SupervisorController(store: store, keychain: keychain, consent: ConsentFlag(consent),
                                    configuration: { config }, defaults: defaults, drainInterval: .seconds(3600))
    }

    @Test func offByDefaultAndNeedsConsent() async throws {
        let (store, dir) = try makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let keychain = KeychainService(service: "com.metacogna.butler.suptests.\(UUID().uuidString)")
        let controller = controller(store: store, dir: dir, consent: false, keychain: keychain)
        #expect(!controller.enabled && controller.status == .off && !controller.feed.enabled)
        controller.enabled = true
        await controller.refresh()
        #expect(controller.status == .off && !controller.feed.enabled)  // no cloud consent, nothing runs
    }

    @Test func startsDeliversAndStops() async throws {
        let (store, dir) = try makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let keychain = KeychainService(service: "com.metacogna.butler.suptests.\(UUID().uuidString)")
        defer { Task { for account in ["butler.supervisor.store", "butler.supervisor.approval"] {
            try? await keychain.deleteSecret(account: account)
        } } }
        let controller = controller(store: store, dir: dir, consent: true, keychain: keychain)
        controller.enabled = true
        await controller.refresh()
        guard case .running = controller.status else {
            Issue.record("status \(controller.status)")
            return
        }
        await controller.feed.record { [try $0.goalDecided("approved", stepCount: 2, goalID: "g")] }
        await RuntimeTraceRecorder(store: store, supervisor: controller.feed).record(trace)
        #expect(try await store.supervisorOutboxCount() == 2)
        #expect(await controller.drainOnce() == 2)
        #expect(try await store.supervisorOutboxCount() == 0 && controller.delivered == 2)
        controller.enabled = false
        await controller.refresh()
        #expect(controller.status == .off && !controller.feed.enabled)
    }
}
