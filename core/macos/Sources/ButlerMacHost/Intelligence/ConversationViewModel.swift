import AppKit
import ButlerCore
import ButlerIntelligenceHost
import Foundation
import SwiftUI

/// The Ask tab (P4.5, P4.6). Streams answers from the runtime, lets the person stop or retry,
/// keeps conversations ephemeral unless saved (D3), and tracks token use against a soft budget.
@MainActor
public final class ConversationViewModel: ObservableObject {
    public static let softBudgetKey = "butler.conversation.softBudgetTokens"
    public static let defaultSoftBudget = 200_000

    public typealias ConnectionProvider = @MainActor () async throws -> RuntimeConnection

    @Published public private(set) var transcript = ConversationTranscript()
    @Published public var input = ""
    @Published public var useLargerModel = false
    /// Shape-only corrections for the Supervisor (S4); nil or off records nothing.
    public var supervisor: SupervisorFeed?
    @Published public private(set) var saved = false
    @Published public private(set) var budgetExceeded = false
    /// Set when the last question reads like a goal (P5.4); the UI offers to plan it as a guided goal.
    @Published public private(set) var suggestedGoal: String?

    /// Tools offered to the model (from the runtime controller); empty means plain chat.
    public var tools: @MainActor () async -> [RuntimeToolDefinition] = { [] }
    /// Fast-tier intent check; nil disables it.
    public var interpreter: IntentInterpreter?
    /// Opens a source the answer used (notes only; other kinds are shown, not opened).
    public var reveal: @MainActor (String) async -> Void = { _ in }

    private let connection: ConnectionProvider
    private let store: EncryptedStore?
    private let defaults: UserDefaults
    private let timeout: Duration
    private var task: Task<Void, Never>?
    @Published public private(set) var sending = false
    private var createdAtMs = ConversationViewModel.nowMs()

    public init(store: EncryptedStore?, defaults: UserDefaults = .standard, timeout: Duration = .seconds(120),
                connection: @escaping ConnectionProvider) {
        self.store = store
        self.defaults = defaults
        self.timeout = timeout
        self.connection = connection
    }

    public var softBudget: Int {
        let value = defaults.integer(forKey: Self.softBudgetKey)
        return value > 0 ? value : Self.defaultSoftBudget
    }

    public var canSend: Bool {
        !sending && !transcript.isStreaming && !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func send() {
        let question = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !sending, !transcript.isStreaming else { return }
        input = ""
        suggestedGoal = nil
        sending = true
        let hint: RuntimeComplexityHint? = useLargerModel ? .deep : nil
        if useLargerModel { note(.largerModel) }
        Task { [weak self] in
            guard let self else { return }
            let request = self.transcript.ask(question, hint: hint, tools: await self.tools())
            self.sending = false
            self.run(request)
            if let interpreter = self.interpreter, await interpreter.interpret(question) == .planGoal {
                self.suggestedGoal = question
            }
        }
    }

    public func dismissGoalSuggestion() {
        suggestedGoal = nil
    }

    public func retry() {
        guard !transcript.isStreaming else { return }
        let hint: RuntimeComplexityHint? = useLargerModel ? .deep : nil
        note(.retry)
        Task { [weak self] in
            guard let self, let request = self.transcript.retryLast(hint: hint, tools: await self.tools()) else { return }
            self.run(request)
        }
    }

    /// Cancels the stream; the runtime request is cancelled by the stream's termination handler.
    public func stop() {
        if transcript.isStreaming { note(.stop) }
        task?.cancel()
    }

    private func note(_ kind: SupervisorEventFactory.Correction) {
        guard let supervisor else { return }
        let session = transcript.id
        let tier = transcript.turns.last(where: { $0.role == .assistant })?.tier
        Task { await supervisor.record { [try $0.correction(kind, sessionID: session, requestID: nil, tier: tier)] } }
    }

    public func save() async {
        saved = true
        await persist()
    }

    public func forget() async {
        task?.cancel()
        let id = transcript.id
        supervisor?.sessionEnded(id)  // the Supervisor may reflect on how it went (shape only)
        transcript = ConversationTranscript()
        saved = false
        budgetExceeded = false
        createdAtMs = Self.nowMs()
        try? await store?.forgetConversation(id: id)
    }

    // MARK: - Streaming

    private func run(_ request: RuntimeModelRequest) {
        let timeout = self.timeout
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let stream = try await self.connection().stream(request, timeout: timeout)
                for try await event in stream {
                    self.transcript.apply(event)
                }
                if self.transcript.isStreaming {
                    self.transcript.fail(Task.isCancelled ? CancellationError() : RuntimeHostError.protocolViolation("stream ended early"))
                }
            } catch {
                self.transcript.fail(Task.isCancelled ? CancellationError() : error)
            }
            self.finishTurn()
        }
    }

    private func finishTurn() {
        budgetExceeded = transcript.totalTokens > softBudget
        if let last = transcript.turns.last, last.state == .complete {
            // VoiceOver hears completion without focus moving (no focus stealing).
            AccessibilityNotification.Announcement(ButlerCopy.conversationAnswerReady).post()
        }
        Task { await persist() }
    }

    /// Metadata always (counts, tokens, models); title and turn text only when saved (D3).
    private func persist() async {
        guard let store else { return }
        let record = ConversationRecord(
            id: transcript.id, createdAtMs: createdAtMs, updatedAtMs: Self.nowMs(), saved: saved,
            title: saved ? transcript.turns.first(where: { $0.role == .user }).map { String($0.text.prefix(60)) } : nil,
            turnCount: transcript.turns.count, inputTokens: transcript.inputTokens,
            outputTokens: transcript.outputTokens, models: transcript.models
        )
        try? await store.saveConversation(record)
        guard saved else { return }
        let base = createdAtMs
        let turns = transcript.turns.enumerated().compactMap { index, turn -> ConversationTurnRecord? in
            guard turn.state == .complete || turn.role == .user else { return nil }
            return ConversationTurnRecord(id: turn.id, conversationID: transcript.id, atMs: base + Int64(index),
                                          role: turn.role == .user ? .user : .assistant, text: turn.text, model: turn.model)
        }
        try? await store.replaceConversationTurns(turns, for: record)
    }

    static func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    // MARK: - Copy

    public static func message(for failure: ConversationFailure) -> String {
        switch failure {
        case .rateLimited: ButlerCopy.conversationErrorRateLimited
        case .unavailable: ButlerCopy.conversationErrorUnavailable
        case .auth: ButlerCopy.conversationErrorAuth
        case .policy: ButlerCopy.conversationErrorPolicy
        case .timeout: ButlerCopy.conversationErrorTimeout
        case .generic: ButlerCopy.conversationErrorGeneric
        }
    }
}
