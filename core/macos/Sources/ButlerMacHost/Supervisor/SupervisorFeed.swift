import ButlerCore
import ButlerIntelligenceHost
import Foundation

/// Thread-safe on/off switch shared by the controller and every event producer.
public final class SupervisorSwitch: @unchecked Sendable {
    private let lock = NSLock()
    private var on = false

    public init() {}
    public var isOn: Bool { lock.withLock { on } }
    func set(_ value: Bool) { lock.withLock { on = value } }
}

/// What producers (trace recorder, conversation, lessons, goals) use to report shape-only events (S4).
/// Nothing is recorded while the Supervisor is off: there is no point keeping events nobody will read.
public struct SupervisorFeed: Sendable {
    public let store: EncryptedStore
    public let factory: SupervisorEventFactory
    public let toggle: SupervisorSwitch
    private let onSessionEnd: (@Sendable (String) -> Void)?

    public init(store: EncryptedStore, toggle: SupervisorSwitch, now: @escaping @Sendable () -> Date = Date.init,
                onSessionEnd: (@Sendable (String) -> Void)? = nil) {
        self.store = store
        self.toggle = toggle
        self.onSessionEnd = onSessionEnd
        let reference: SupervisorEventFactory.Reference = { prefix, raw in store.supervisorRef(prefix, raw) }
        self.factory = SupervisorEventFactory(workspaceID: store.supervisorWorkspaceID, reference: reference, now: now)
    }

    public var enabled: Bool { toggle.isOn }

    /// Builds and enqueues events when enabled; a builder error drops the event, never the caller's work.
    public func record(_ build: @Sendable (SupervisorEventFactory) throws -> [SupervisorEvent]) async {
        guard enabled, let events = try? build(factory) else { return }
        try? await store.enqueueSupervisorEvents(events, nowMs: Int64(Date().timeIntervalSince1970 * 1000))
    }

    /// A conversation ended (forgotten or closed): the Supervisor may reflect on it now (S5). Raw id in, keyed
    /// reference out; nothing happens while the Supervisor is off.
    public func sessionEnded(_ sessionID: String) {
        guard enabled else { return }
        onSessionEnd?(store.supervisorRef("sess", sessionID))
    }
}

/// The policy hash Butler pins (ADR-0020): the Supervisor refuses to start against any other policy.json.
/// Changing docs/supervisor/policy.json is a human decision and requires updating this value in the same change.
public enum SupervisorPolicy {
    public static let pinnedSHA256 = "52cf510b22394a5280ea36e24232fec218e7e548867bb258f81f2a0777ca364d"
}
