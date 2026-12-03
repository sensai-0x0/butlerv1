import ButlerCore
import ButlerIntelligenceHost
import CryptoKit
import Foundation

/// Runs the Supervisor process and delivers the outbox to it (S4, ADR-0020).
///
/// Off by default; runs only while the person has turned it on and cloud inference consent is on. Keys never leave
/// the Keychain except inside `supervisor.hello` over the private pipe. Delivery is at least once (the Supervisor
/// deduplicates); failures back off per batch; a crashed process is restarted a bounded number of times.
@MainActor
public final class SupervisorController: ObservableObject {
    public enum Status: Equatable, Sendable {
        case off, starting, running(storeRevision: String), failed(String), unavailableInThisBuild
    }

    public typealias ConfigurationFactory = @Sendable () -> RuntimeLaunchConfiguration?

    /// How far the Supervisor may go (policy.json modes). A person's choice; the default only reviews and
    /// suggests. Testing suggestions and undoing a promoted change on a guardrail breach are opt-in.
    public enum Autonomy: String, CaseIterable, Sendable {
        case reflect, experiment
        case governed = "governed_improvement"
    }
    public static let autonomyKey = "butler.supervisor.autonomy"
    public static let enabledKey = "butler.supervisor.enabled"
    public static let lastMaintainedKey = "butler.supervisor.lastMaintained"
    static let storeKeyAccount = "butler.supervisor.store"
    static let approvalKeyAccount = "butler.supervisor.approval"
    static let maxRestarts = 5

    @Published public private(set) var status: Status = .off
    @Published public private(set) var delivered = 0
    @Published public private(set) var reflections = 0
    /// The last daily prune's report (ADR-0027), for the settings card and tests.
    @Published public private(set) var lastMaintenance: SupervisorMaintenanceReport?
    @Published public var autonomy: Autonomy {
        didSet {
            guard autonomy != oldValue else { return }
            defaults.set(autonomy.rawValue, forKey: Self.autonomyKey)
            Task { await restart() }  // the mode is fixed at hello
        }
    }
    /// Approves, promotes and rolls back (S7); set by the app once the runtime exists.
    public var governor: SupervisorGovernor?
    @Published public var enabled: Bool {
        didSet {
            defaults.set(enabled, forKey: Self.enabledKey)
            Task { await refresh() }
        }
    }

    public let toggle = SupervisorSwitch()
    private let store: EncryptedStore
    private let keychain: KeychainService
    private let consent: CloudInferenceConsentStore
    private let launcher: RuntimeLauncher
    private let configuration: ConfigurationFactory
    private let defaults: UserDefaults
    private let drainInterval: Duration
    private let hostHandler: SupervisorClient.HostHandler?
    private let idleAfter: TimeInterval
    /// Sessions seen in delivered events and when they were last active; reflected on once idle (S5).
    private var lastSeen: [String: Date] = [:]
    /// The daily `supervisor.maintain` prune; the last success survives relaunch.
    private var maintenance: SupervisorMaintenanceSchedule
    private var handle: RuntimeProcessHandle?
    private var client: SupervisorClient?
    private var drainTask: Task<Void, Never>?
    private var restarts = 0
    private var stopping = false
    private var reconciling = false
    private var reconcileAgain = false

    public init(store: EncryptedStore, keychain: KeychainService, consent: CloudInferenceConsentStore,
                launcher: RuntimeLauncher = FoundationRuntimeLauncher(),
                configuration: @escaping ConfigurationFactory = SupervisorController.developmentConfiguration,
                defaults: UserDefaults = .standard, drainInterval: Duration = .seconds(5),
                hostHandler: SupervisorClient.HostHandler? = nil, idleAfter: TimeInterval = 30 * 60) {
        self.hostHandler = hostHandler
        self.idleAfter = idleAfter
        self.store = store
        self.keychain = keychain
        self.consent = consent
        self.launcher = launcher
        self.configuration = configuration
        self.defaults = defaults
        self.drainInterval = drainInterval
        self.enabled = defaults.bool(forKey: Self.enabledKey)
        self.autonomy = defaults.string(forKey: Self.autonomyKey).flatMap(Autonomy.init(rawValue:)) ?? .reflect
        self.maintenance = SupervisorMaintenanceSchedule(lastSuccess: defaults.object(forKey: Self.lastMaintainedKey) as? Date)
    }

    public var feed: SupervisorFeed {
        SupervisorFeed(store: store, toggle: toggle, onSessionEnd: { [weak self] ref in
            Task { @MainActor in await self?.sessionEnded(ref) }
        })
    }

    /// Reflection needs the model, so it is asked for only when Butler can serve host.model.generate.
    var mode: String { hostHandler == nil ? "observe" : autonomy.rawValue }

    /// The connected client, for the governor.
    public var connectedClient: SupervisorClient? { client }

    private func restart() async {
        guard client != nil else { return }
        await stop()
        await refresh()
    }

    /// Model calls go to the runtime (S5); approval and rollback requests go to the governor (S7).
    private func combinedHandler() -> SupervisorClient.HostHandler {
        let model = hostHandler
        return { [weak self] method, params in
            if method == "host.model.generate", let model { return await model(method, params) }
            if let governor = await MainActor.run(body: { self?.governor }) {
                return await governor.handle(method: method, params: params)
            }
            return .failure(SupervisorProtocolError(code: .notAllowed, message: "\(method) is not served"))
        }
    }

    /// Reconcile with the setting and consent. Safe to call after any change, from anywhere: calls are serialised,
    /// and a call that arrives mid-transition is folded into one more pass, so two processes are never launched.
    public func refresh() async {
        if reconciling {
            reconcileAgain = true
            while reconciling { await Task.yield() }
            return
        }
        reconciling = true
        defer { reconciling = false }
        repeat {
            reconcileAgain = false
            let allowed = enabled ? await consent.cloudInferenceConsent().enabled : false
            if allowed, client == nil { await start() }
            if !allowed, client != nil || toggle.isOn || status != .off { await stop() }
        } while reconcileAgain
    }

    private func start() async {
        guard let launch = configuration() else {
            status = .unavailableInThisBuild
            return
        }
        status = .starting
        stopping = false
        toggle.set(true)
        do {
            let handle = try launcher.launch(launch)
            let client = SupervisorClient(transport: handle.transport, hostHandler: combinedHandler())
            await client.start()
            let info = try await client.hello(storeKey: try await key(Self.storeKeyAccount),
                                              approvalPublicKey: try await approvalPublicKey(),
                                              workspaceID: store.supervisorWorkspaceID, mode: mode,
                                              policySHA256: SupervisorPolicy.pinnedSHA256, hostVersion: launch.hostVersion)
            self.handle = handle
            self.client = client
            status = .running(storeRevision: info.storeRevision)
            drainTask = Task { [weak self] in await self?.drainLoop() }
            Task { [weak self] in
                let code = await handle.waitForExit()
                await self?.exited(code)
            }
        } catch {
            status = .failed(Self.describe(error))
            await stop(keepFailure: true)
        }
    }

    public func stop(keepFailure: Bool = false) async {
        stopping = true
        toggle.set(false)
        drainTask?.cancel()
        drainTask = nil
        if let client { await client.shutdown() }
        if let handle { await handle.terminate() }
        client = nil
        handle = nil
        if !keepFailure { status = .off }
    }

    private func exited(_ code: Int32) async {
        guard !stopping else { return }
        client = nil
        handle = nil
        drainTask?.cancel()
        restarts += 1
        guard restarts <= Self.maxRestarts else {
            status = .failed("The Supervisor stopped repeatedly (exit \(code)).")
            toggle.set(false)
            return
        }
        status = .starting
        try? await Task.sleep(for: .seconds(min(30, 1 << restarts)))
        await refresh()
    }

    // MARK: Delivery

    private func drainLoop() async {
        while !Task.isCancelled {
            await drainOnce()
            await reflectOnIdleSessions()
            await maintainIfDue()
            try? await Task.sleep(for: drainInterval)
        }
    }

    /// Delivers one batch; returns how many events the Supervisor took (accepted, duplicate or dead-lettered).
    @discardableResult
    public func drainOnce(now: Date = Date()) async -> Int {
        guard let client else { return 0 }
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)
        guard let batch = try? await store.pendingSupervisorEvents(limit: 100, nowMs: nowMs), !batch.isEmpty else { return 0 }
        let seqs = batch.map(\.seq)
        do {
            let outcome = try await client.ingest(batch.map(\.event))
            try await store.markSupervisorEventsDelivered(seqs)
            delivered += batch.count
            noteSessions(batch.map(\.event))
            for session in outcome.reflectDue { await reflect(session) }
            return batch.count
        } catch {
            let attempts = batch.map(\.attempts).max() ?? 0
            let backoffMs = Int64(min(600_000, 5_000 << min(attempts, 7)))
            try? await store.deferSupervisorEvents(seqs, untilMs: nowMs + backoffMs)
            return 0
        }
    }

    // MARK: Reflection triggers (S5): session end, idle sessions, and what ingest reports as due

    private func noteSessions(_ events: [SupervisorEvent]) {
        for event in events {
            let at = SupervisorCanonical.date(event.occurredAt) ?? Date()
            for ref in event.objects where ref.objectType == .session {
                lastSeen[ref.objectId] = max(lastSeen[ref.objectId] ?? .distantPast, at)
            }
        }
    }

    /// Reflects on sessions that have been quiet for `idleAfter`; each is forgotten once asked.
    @discardableResult
    public func reflectOnIdleSessions(now: Date = Date()) async -> Int {
        let idle = lastSeen.filter { now.timeIntervalSince($0.value) >= idleAfter }.map(\.key).sorted()
        for session in idle {
            lastSeen[session] = nil
            await reflect(session)
        }
        return idle.count
    }

    func sessionEnded(_ ref: String) async {
        await drainOnce()  // deliver the session's last events first
        lastSeen[ref] = nil
        await reflect(ref)
    }

    /// Deferrals (interval, budget, mode, nothing new) are normal; failures are retried by a later trigger.
    private func reflect(_ session: String) async {
        guard hostHandler != nil, let client else { return }
        if case .reflected? = try? await client.reflect(session: session) { reflections += 1 }
    }

    // MARK: Maintenance (ADR-0027): one prune a day

    /// Runs `supervisor.maintain` when a day has passed since the last success. Only in modes that may write
    /// supervisor memory (not observe), which are also the ones that serve the mem_agent's model calls. A refusal
    /// or failure (including a retryable `conflict` while a prune is running) waits an hour before trying again.
    @discardableResult
    public func maintainIfDue(now: Date = Date()) async -> Bool {
        guard hostHandler != nil, let client, maintenance.isDue(at: now) else { return false }
        do {
            lastMaintenance = try await client.maintain()
            maintenance.recordSuccess(at: now)
            defaults.set(now, forKey: Self.lastMaintainedKey)
            return true
        } catch {
            maintenance.recordFailure(at: now)
            return false
        }
    }

    // MARK: Keys and configuration

    private func key(_ account: String) async throws -> Data {
        if let stored = try await keychain.loadSecret(account: account), let data = Data(base64Encoded: stored), data.count == 32 {
            return data
        }
        let fresh = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        try await keychain.saveSecret(fresh.base64EncodedString(), account: account)
        return fresh
    }

    /// The Ed25519 key Butler.app signs approvals with (S7); the Supervisor only ever sees the public half.
    private func approvalPublicKey() async throws -> Data {
        let raw = try await key(Self.approvalKeyAccount)
        return try Curve25519.Signing.PrivateKey(rawRepresentation: raw).publicKey.rawRepresentation
    }

    static func describe(_ error: Error) -> String {
        switch error {
        case SupervisorClientError.refused(let code, _): "The Supervisor refused to start (\(code))."
        case SupervisorClientError.timeout: "The Supervisor did not answer in time."
        default: "The Supervisor could not start."
        }
    }

    public nonisolated static func developmentConfiguration() -> RuntimeLaunchConfiguration? {
        #if DEBUG
        guard let uv = RuntimeLaunchConfiguration.locateUV() else { return nil }
        let root = URL(fileURLWithPath: #filePath)  // …/core/macos/Sources/ButlerMacHost/Supervisor/<file>
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let package = root.appendingPathComponent("core/intelligence/supervisor")
        let policy = root.appendingPathComponent("docs/supervisor/policy.json")
        guard FileManager.default.fileExists(atPath: package.appendingPathComponent("pyproject.toml").path) else { return nil }
        let storeDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Butler/Supervisor")
        var configuration = RuntimeLaunchConfiguration(
            executableURL: uv,
            arguments: ["run", "--project", package.path, "--locked", "--quiet", "butler-supervisor-serve",
                        "--dir", storeDir.path, "--policy", policy.path],
            workingDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("butler-supervisor-\(getuid())"),
            hostVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev",
            helloTimeout: .seconds(120))
        configuration.logCategory = "supervisor"
        return configuration
        #else
        return nil  // packaging inside the signed app is decision D2
        #endif
    }
}
