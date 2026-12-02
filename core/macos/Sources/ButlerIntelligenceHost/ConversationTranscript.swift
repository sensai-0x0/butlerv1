import ButlerCore
import Foundation

/// Butler-owned conversation state (P4.1, ADR-0002): the runtime is stateless, so every request
/// carries this history. Pure value type — the view model renders it, tests drive it directly.
public struct ConversationTranscript: Sendable, Equatable {
    public struct Turn: Sendable, Equatable, Identifiable {
        public enum Role: String, Sendable { case user, assistant }
        public enum State: Sendable, Equatable { case streaming, complete, stopped, failed(ConversationFailure) }

        public let id: String
        public let role: Role
        public var text: String
        public var state: State
        public var model: String?
        public var tier: String?
        public var sources: [RuntimeSourceRef] = []
        /// The reasoning card (ADR-0008), shown collapsed; nil when the card was skipped or failed.
        public var card: RuntimeReasoningCard?
        public var reflection: RuntimeTurnReflection?

        public init(id: String = UUID().uuidString, role: Role, text: String, state: State = .complete, model: String? = nil) {
            self.id = id
            self.role = role
            self.text = text
            self.state = state
            self.model = model
        }
    }

    public let id: String
    public private(set) var turns: [Turn] = []
    public private(set) var inputTokens = 0
    public private(set) var outputTokens = 0
    public private(set) var models: [String] = []

    public init(id: String = UUID().uuidString) {
        self.id = id
    }

    public var totalTokens: Int { inputTokens + outputTokens }
    public var isStreaming: Bool { turns.last?.state == .streaming }

    /// Appends the question and an empty streaming answer; returns the request to send.
    public mutating func ask(_ text: String, profile: String = "chat.default", hint: RuntimeComplexityHint? = nil,
                             tools: [RuntimeToolDefinition] = []) -> RuntimeModelRequest {
        turns.append(Turn(role: .user, text: text))
        let history = completedHistory()
        turns.append(Turn(role: .assistant, text: "", state: .streaming))
        return RuntimeModelRequest(modelProfile: profile, messages: history, tools: tools.isEmpty ? nil : tools,
                                   metadata: RuntimeRequestMetadata(sessionId: id, complexityHint: hint, supervision: .card))
    }

    /// Re-asks the most recent question after a failure or stop.
    public mutating func retryLast(hint: RuntimeComplexityHint? = nil, tools: [RuntimeToolDefinition] = []) -> RuntimeModelRequest? {
        guard let lastUser = turns.lastIndex(where: { $0.role == .user }) else { return nil }
        let question = turns[lastUser].text
        turns.removeSubrange(lastUser...)
        return ask(question, hint: hint, tools: tools)
    }

    public mutating func apply(_ event: RuntimeModelEvent) {
        guard var answer = turns.last, answer.role == .assistant, answer.state == .streaming else { return }
        switch event {
        case .textDelta(let text):
            answer.text += text
        case .done(let response):
            answer.text = response.content ?? answer.text
            answer.state = .complete
            answer.model = response.model
            answer.tier = response.tier
            answer.sources = response.sources ?? []
            answer.card = response.card
            answer.reflection = response.reflection
            record(usage: response.usage, model: response.model)
        case .error(let payload):
            answer.state = .failed(ConversationFailure(code: payload.code))
        case .usage, .toolCallDelta, .structuredDelta:
            return
        }
        turns[turns.count - 1] = answer
    }

    public mutating func fail(_ error: Error) {
        guard var answer = turns.last, answer.role == .assistant, answer.state == .streaming else { return }
        answer.state = error is CancellationError ? .stopped : .failed(ConversationFailure(error))
        turns[turns.count - 1] = answer
    }

    /// Plain question/answer history for the next request: completed answers only, never partial ones.
    private func completedHistory() -> [RuntimeMessage] {
        var messages: [RuntimeMessage] = []
        for turn in turns {
            switch (turn.role, turn.state) {
            case (.user, _):
                messages.append(.user(turn.text))
            case (.assistant, .complete) where !turn.text.isEmpty:
                messages.append(RuntimeMessage(role: .assistant, content: [.text(turn.text)]))
            default:
                continue
            }
        }
        // Consecutive user turns (after a failed answer) are merged so roles alternate.
        return messages.reduce(into: []) { merged, message in
            if let last = merged.last, last.role == .user, message.role == .user,
               case .text(let previous)? = last.content.first, case .text(let next)? = message.content.first {
                merged[merged.count - 1] = .user(previous + "\n\n" + next)
            } else {
                merged.append(message)
            }
        }
    }

    private mutating func record(usage: RuntimeUsage, model: String) {
        inputTokens += usage.inputTokens
        outputTokens += usage.outputTokens
        if !models.contains(model) { models.append(model) }
    }
}

/// What the person sees when an answer fails, mapped from typed runtime errors.
public enum ConversationFailure: String, Sendable, Equatable {
    case rateLimited, unavailable, auth, policy, timeout, generic

    public init(code: RuntimeErrorCode) {
        switch code {
        case .providerRateLimited: self = .rateLimited
        case .providerUnavailable: self = .unavailable
        case .providerAuth: self = .auth
        case .policyDenied: self = .policy
        case .timeout: self = .timeout
        default: self = .generic
        }
    }

    public init(_ error: Error) {
        switch error {
        case RuntimeHostError.runtime(let payload): self.init(code: payload.code)
        case RuntimeHostError.timeout: self = .timeout
        case RuntimeHostError.notRunning, RuntimeHostError.connectionLost: self = .unavailable
        default: self = .generic
        }
    }

    public var isRetryable: Bool { self != .policy && self != .auth }
}
