import Foundation

/// One shape-only record per model call (P7.1). No prompt, answer, snippet, or argument text —
/// only ids, routing, counts, timing, and outcome, so it can be stored and evaluated safely.
public struct RuntimeCallTrace: Sendable, Equatable {
    public enum Outcome: String, Sendable { case ok, cancelled, timeout, stale, error }

    public let method: String  // "generate" | "stream"
    public let profile: String
    public let requestId: String
    public let sessionId: String?
    public let provider: String?
    public let model: String?
    public let tier: String?
    public let promptVersion: String?
    public let toolRounds: Int
    public let sourceCount: Int
    public let contextRefCount: Int
    public let inputTokens: Int
    public let outputTokens: Int
    public let costMicrosUSD: Int?
    public let latencyMs: Int
    public let firstEventMs: Int?
    public let outcome: Outcome
    public let errorCode: String?
    /// Shape-only turn reflection and active bundle (ADR-0021, ADR-0022); feed the Supervisor (S4).
    public var reflection: RuntimeTurnReflection? = nil
    public var bundleVersion: String? = nil

    static func outcome(of error: Error) -> (Outcome, String?) {
        switch error {
        case is CancellationError: return (.cancelled, nil)
        case RuntimeHostError.timeout: return (.timeout, "timeout")
        case RuntimeHostError.staleGeneration: return (.stale, nil)
        case RuntimeHostError.runtime(let payload):
            return (payload.code == .cancelled ? .cancelled : .error, payload.code.rawValue)
        case RuntimeHostError.connectionLost: return (.error, "connection_lost")
        case RuntimeHostError.protocolViolation: return (.error, "protocol_violation")
        default: return (.error, "unknown")
        }
    }
}

public typealias RuntimeCallObserver = @Sendable (RuntimeCallTrace) async -> Void

/// List prices per million tokens (input, output) for cost estimates. Unknown models are not priced.
/// Source: Anthropic model table (cached 2026-11-03); update with the tier table (ADR-0019).
public enum RuntimeCostTable {
    static let perMillionUSD: [String: (input: Double, output: Double)] = [
        "claude-opus-5-5": (4.00, 20.00),
        "claude-sonnet-5-5": (2.00, 10.00),
        "claude-haiku-5-5": (0.10, 0.50),
    ]

    /// Micro-dollars: tokens × $/MTok (1e6 micros per dollar cancels 1e6 tokens per MTok).
    public static func microsUSD(model: String?, inputTokens: Int, outputTokens: Int) -> Int? {
        guard let model, let price = perMillionUSD[model] else { return nil }
        return Int((Double(inputTokens) * price.input + Double(outputTokens) * price.output).rounded())
    }
}

struct TraceClock {
    let start = ContinuousClock.now
    func elapsedMs() -> Int {
        let elapsed = ContinuousClock.now - start
        return Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
    }
}

extension RuntimeCallTrace {
    static func make(method: String, request: RuntimeModelRequest, response: RuntimeModelResponse?, error: Error?,
                     clock: TraceClock, firstEventMs: Int?) -> RuntimeCallTrace {
        let (outcome, code) = error.map(Self.outcome(of:)) ?? (.ok, nil)
        return RuntimeCallTrace(
            method: method, profile: request.modelProfile, requestId: request.requestId,
            sessionId: request.metadata?.sessionId, provider: response?.provider, model: response?.model,
            tier: response?.tier, promptVersion: response?.promptVersion, toolRounds: response?.toolRounds ?? 0,
            sourceCount: response?.sources?.count ?? 0, contextRefCount: request.metadata?.contextRefIds?.count ?? 0,
            inputTokens: response?.usage.inputTokens ?? 0, outputTokens: response?.usage.outputTokens ?? 0,
            costMicrosUSD: RuntimeCostTable.microsUSD(model: response?.model, inputTokens: response?.usage.inputTokens ?? 0,
                                                     outputTokens: response?.usage.outputTokens ?? 0),
            latencyMs: clock.elapsedMs(), firstEventMs: firstEventMs, outcome: outcome, errorCode: code,
            reflection: response?.reflection, bundleVersion: response?.bundleVersion
        )
    }
}
