import ButlerCore
import ButlerIntelligenceHost
import Foundation

/// Stores one sealed `TelemetryEvent` per runtime model call (P7.1). Butler's own record is the
/// source of truth; LangSmith (ADR-0018) is only an optional developer view.
public struct RuntimeTraceRecorder: Sendable {
    public static let category = "runtime.call"
    private let store: EncryptedStore
    private let supervisor: SupervisorFeed?

    public init(store: EncryptedStore, supervisor: SupervisorFeed? = nil) {
        self.store = store
        self.supervisor = supervisor
    }

    public var observer: RuntimeCallObserver {
        { trace in await self.record(trace) }
    }

    public func record(_ trace: RuntimeCallTrace) async {
        let event = Self.event(for: trace, nowMs: Int64(Date().timeIntervalSince1970 * 1000))
        // When the Supervisor is on, its shape-only events are written in the same transaction (S4).
        if let supervisor, supervisor.enabled, let events = try? supervisor.factory.events(for: trace) {
            try? await store.appendTelemetryEvent(event, supervisorEvents: events)
        } else {
            try? await store.appendTelemetryEvent(event)
        }
    }

    static func event(for trace: RuntimeCallTrace, nowMs: Int64) -> TelemetryEvent {
        var tags: [String: String] = [
            "method": trace.method, "profile": trace.profile, "request_id": trace.requestId,
            "outcome": trace.outcome.rawValue, "tool_rounds": String(trace.toolRounds),
            "sources": String(trace.sourceCount), "context_refs": String(trace.contextRefCount),
            "input_tokens": String(trace.inputTokens), "output_tokens": String(trace.outputTokens),
        ]
        let optional: [String: String?] = [
            "session_id": trace.sessionId, "provider": trace.provider, "model": trace.model, "tier": trace.tier,
            "prompt_version": trace.promptVersion, "error_code": trace.errorCode,
            "cost_micros_usd": trace.costMicrosUSD.map(String.init), "first_event_ms": trace.firstEventMs.map(String.init),
        ]
        for case let (key, value?) in optional { tags[key] = value }
        return TelemetryEvent(category: category, metricName: "latency", valueMs: Double(trace.latencyMs),
                              count: trace.inputTokens + trace.outputTokens, tags: tags, timestampMs: nowMs)
    }
}
