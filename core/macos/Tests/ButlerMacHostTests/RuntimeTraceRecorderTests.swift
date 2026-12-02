import ButlerCore
@testable import ButlerIntelligenceHost
@testable import ButlerMacHostKit
import CryptoKit
import Foundation
import Testing

@Suite struct RuntimeTraceRecorderTests {
    static let trace = RuntimeCallTrace(
        method: "stream", profile: "chat.default", requestId: "r1", sessionId: "s1", provider: "anthropic",
        model: "claude-haiku-5-5", tier: "fast", promptVersion: "chat-v1", toolRounds: 1, sourceCount: 2,
        contextRefCount: 0, inputTokens: 100, outputTokens: 40, costMicrosUSD: 30, latencyMs: 812, firstEventMs: 120,
        outcome: .ok, errorCode: nil)

    @Test func eventCarriesShapeOnlyTags() {
        let event = RuntimeTraceRecorder.event(for: Self.trace, nowMs: 5)
        #expect(event.category == "runtime.call" && event.valueMs == 812 && event.count == 140)
        #expect(event.tags["tier"] == "fast" && event.tags["prompt_version"] == "chat-v1" && event.tags["first_event_ms"] == "120")
        #expect(event.tags["error_code"] == nil)
        let allowed: Set<String> = ["method", "profile", "request_id", "outcome", "tool_rounds", "sources", "context_refs",
                                    "input_tokens", "output_tokens", "session_id", "provider", "model", "tier",
                                    "prompt_version", "error_code", "cost_micros_usd", "first_event_ms"]
        #expect(Set(event.tags.keys).isSubset(of: allowed))
    }

    @Test func recordsIntoTheEncryptedStore() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("butler-trace-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try EncryptedStore(directoryURL: dir, encryptionKey: SymmetricKey(size: .bits256))
        await RuntimeTraceRecorder(store: store).observer(Self.trace)
        let events = try await store.listTelemetryEvents(category: RuntimeTraceRecorder.category)
        #expect(events.count == 1 && events.first?.tags["model"] == "claude-haiku-5-5")
    }
}
