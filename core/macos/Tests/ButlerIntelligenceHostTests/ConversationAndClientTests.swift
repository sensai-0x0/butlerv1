import ButlerCore
@testable import ButlerIntelligenceHost
import Foundation
import Testing

@Suite struct ConversationTranscriptTests {
    static func done(_ text: String, model: String = "claude-haiku-5-5", input: Int = 3, output: Int = 5) -> RuntimeModelResponse {
        RuntimeModelResponse(requestId: "r", content: text, structuredOutput: nil, toolCalls: [], finishReason: .stop,
                             usage: RuntimeUsage(inputTokens: input, outputTokens: output, cacheReadTokens: nil, cacheWriteTokens: nil),
                             provider: "anthropic", model: model)
    }

    @Test func askStreamsAndCompletesWithUsageAndModel() {
        var transcript = ConversationTranscript(id: "c1")
        let request = transcript.ask("What changed?")
        #expect(request.modelProfile == "chat.default")
        #expect(request.metadata?.sessionId == "c1" && request.metadata?.complexityHint == nil)
        #expect(request.messages == [.user("What changed?")])
        #expect(transcript.isStreaming)
        transcript.apply(.textDelta("Two "))
        transcript.apply(.textDelta("things."))
        #expect(transcript.turns.last?.text == "Two things.")
        transcript.apply(.done(Self.done("Two things.")))
        #expect(!transcript.isStreaming)
        #expect(transcript.turns.last?.model == "claude-haiku-5-5")
        #expect(transcript.totalTokens == 8 && transcript.models == ["claude-haiku-5-5"])
    }

    @Test func historyCarriesOnlyCompletedAnswersAndAlternatesRoles() {
        var transcript = ConversationTranscript()
        _ = transcript.ask("first")
        transcript.apply(.done(Self.done("answer one")))
        _ = transcript.ask("second")
        transcript.fail(RuntimeHostError.runtime(RuntimeErrorPayload(code: .providerRateLimited, message: "busy")))
        #expect(transcript.turns.last?.state == .failed(.rateLimited))
        let third = transcript.ask("third", hint: .deep)
        #expect(third.metadata?.complexityHint == .deep)
        #expect(third.messages.map(\.role) == [.user, .assistant, .user])
        #expect(third.messages.last == .user("second\n\nthird"))  // failed answer dropped, questions merged
    }

    @Test func retryReplacesTheLastExchangeAndStopIsNotAFailure() throws {
        var transcript = ConversationTranscript()
        _ = transcript.ask("hello")
        transcript.fail(CancellationError())
        #expect(transcript.turns.last?.state == .stopped)
        let maybeRetried = transcript.retryLast()
        let retried = try #require(maybeRetried)
        #expect(retried.messages == [.user("hello")])
        #expect(transcript.turns.count == 2 && transcript.isStreaming)
    }

    @Test(arguments: [
        (RuntimeErrorCode.providerRateLimited, ConversationFailure.rateLimited),
        (.providerUnavailable, .unavailable), (.providerAuth, .auth), (.policyDenied, .policy),
        (.timeout, .timeout), (.internal, .generic),
    ])
    func failuresMapToPlainLanguageCategories(code: RuntimeErrorCode, expected: ConversationFailure) {
        #expect(ConversationFailure(RuntimeHostError.runtime(RuntimeErrorPayload(code: code, message: "x"))) == expected)
    }

    @Test func hostErrorsMapAndPolicyIsNotRetryable() {
        #expect(ConversationFailure(RuntimeHostError.timeout) == .timeout)
        #expect(ConversationFailure(RuntimeHostError.notRunning) == .unavailable)
        #expect(!ConversationFailure.policy.isRetryable && !ConversationFailure.auth.isRetryable)
        #expect(ConversationFailure.rateLimited.isRetryable)
    }
}

@Suite struct RuntimeLLMClientTests {
    @Test func summarizeUsesTheFastProfile() async throws {
        let (connection, runtime, _) = await makeConnection()
        let client = RuntimeLLMClient { connection }
        #expect(try await client.summarize(text: "long text") == "Hello there")
        let params = await runtime.received.first { $0.method == .generate }?.params
        guard case .object(let request)? = params?["request"] else { Issue.record("no request"); return }
        #expect(request["modelProfile"] == .string("summarize.fast"))
    }

    @Test func extractionAndCritiqueSchemasAreValidJSONSchemaShapes() throws {
        for schema in [RuntimeLLMClient.extractionSchema, RuntimeLLMClient.critiqueSchema] {
            #expect(schema["type"] == .string("object"))
            #expect(schema["additionalProperties"] == .bool(false))
        }
        guard case .object(let props)? = RuntimeLLMClient.extractionSchema["properties"] else { Issue.record("no props"); return }
        #expect(Set(props.keys) == ["project_name", "status", "owner", "due_date", "decisions", "risks", "action_items"])
    }
}
