import ButlerCore
import Foundation

// Swift mirrors of shared/schemas/runtime/*.schema.json (ADR-0014, ADR-0015).

public enum RuntimeProtocol {
    public static let version = 1
    public static let supportedVersions = [1]
}

public enum RuntimeMethod: String, Codable, Sendable, CaseIterable {
    case hello = "runtime.hello"
    case ping = "runtime.ping"
    case generate = "runtime.generate"
    case stream = "runtime.stream"
    case cancel = "runtime.cancel"
    case shutdown = "runtime.shutdown"
    case credentialsGet = "host.credentials.get"
    case memorySearch = "host.memory.search"
    case toolPropose = "host.tool.propose"

    /// Methods the runtime may call on Butler for Mac.
    public var isHostMethod: Bool { rawValue.hasPrefix("host.") }
}

public enum RuntimeErrorCode: String, Codable, Sendable, Equatable {
    case invalidRequest = "invalid_request"
    case unsupportedVersion = "unsupported_version"
    case providerAuth = "provider_auth"
    case providerRateLimited = "provider_rate_limited"
    case providerUnavailable = "provider_unavailable"
    case timeout
    case cancelled
    case schemaViolation = "schema_violation"
    case policyDenied = "policy_denied"
    case `internal`
}

public struct RuntimeErrorPayload: Codable, Sendable, Equatable {
    public let code: RuntimeErrorCode
    public let message: String
    public let retryable: Bool
    public let retryAfterMs: Int?

    public init(code: RuntimeErrorCode, message: String, retryable: Bool = false, retryAfterMs: Int? = nil) {
        self.code = code
        self.message = String(message.prefix(500))
        self.retryable = retryable
        self.retryAfterMs = retryAfterMs
    }

    private enum CodingKeys: String, CodingKey { case code, message, retryable, retryAfterMs }

    /// Runtime-supplied text is untrusted: clamp it and strip control characters before any UI sees it.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try c.decode(String.self, forKey: .message)
        let cleaned = String(raw.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.prefix(500))
        self.init(
            code: try c.decode(RuntimeErrorCode.self, forKey: .code),
            message: cleaned.isEmpty ? "Something went wrong in the assistant runtime." : cleaned,
            retryable: try c.decode(Bool.self, forKey: .retryable),
            retryAfterMs: try c.decodeIfPresent(Int.self, forKey: .retryAfterMs).map { min(max($0, 0), 3_600_000) }
        )
    }
}

public struct RuntimeUsage: Codable, Sendable, Equatable {
    public let inputTokens: Int
    public let outputTokens: Int
    public let cacheReadTokens: Int?
    public let cacheWriteTokens: Int?
}

public struct RuntimeToolCallProposal: Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let arguments: [String: JSONValue]
}

public enum RuntimeFinishReason: String, Codable, Sendable {
    case stop, length, refusal, cancelled
    case toolUse = "tool_use"
}

/// A context item an answer was given (P5.3). `sourceRef` is opaque; only the host resolves it.
public struct RuntimeSourceRef: Codable, Sendable, Equatable, Hashable {
    public let id: String
    public let sourceRef: String
    public let title: String?
    public let memoryTier: MemoryTier?

    public init(id: String, sourceRef: String, title: String? = nil, memoryTier: MemoryTier? = nil) {
        self.id = id
        self.sourceRef = sourceRef
        self.title = title
        self.memoryTier = memoryTier
    }
}

public struct RuntimeModelResponse: Codable, Sendable, Equatable {
    public let requestId: String
    public let content: String?
    public let structuredOutput: [String: JSONValue]?
    public let toolCalls: [RuntimeToolCallProposal]
    public let finishReason: RuntimeFinishReason
    public let usage: RuntimeUsage
    public let provider: String
    public let model: String
    public var sources: [RuntimeSourceRef]? = nil
    public var tier: String? = nil
    public var promptVersion: String? = nil
    public var toolRounds: Int? = nil
    public var card: RuntimeReasoningCard? = nil
    public var reflection: RuntimeTurnReflection? = nil
    public var bundleVersion: String? = nil
}

public struct RuntimeModelCapabilities: Codable, Sendable, Equatable {
    public let provider: String
    public let model: String
    public let streaming: Bool
    public let structuredOutput: Bool
    public let toolCalling: Bool
    public let vision: Bool
    public let reasoning: Bool
    public let contextWindow: Int?
    public let maxOutputTokens: Int?
}

public struct RuntimeHelloResult: Codable, Sendable, Equatable {
    public let protocolVersion: Int
    public let runtimeVersion: String
    public let capabilities: [RuntimeModelCapabilities]
    /// The behaviour bundle the runtime is running; the only baseline Butler trusts for promotion and rollback.
    public var bundleVersion: String?
}

/// Streaming event union (`ModelEvent.schema.json`).
public enum RuntimeModelEvent: Sendable, Equatable, Decodable {
    case textDelta(String)
    case toolCallDelta(toolCallId: String, name: String?, argumentsDelta: String)
    case structuredDelta(String)
    case usage(RuntimeUsage)
    case done(RuntimeModelResponse)
    case error(RuntimeErrorPayload)

    private enum CodingKeys: String, CodingKey {
        case type, text, toolCallId, name, argumentsDelta, jsonDelta, usage, response, error
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "text_delta": self = .textDelta(try c.decode(String.self, forKey: .text))
        case "tool_call_delta":
            self = .toolCallDelta(
                toolCallId: try c.decode(String.self, forKey: .toolCallId),
                name: try c.decodeIfPresent(String.self, forKey: .name),
                argumentsDelta: try c.decode(String.self, forKey: .argumentsDelta)
            )
        case "structured_delta": self = .structuredDelta(try c.decode(String.self, forKey: .jsonDelta))
        case "usage": self = .usage(try c.decode(RuntimeUsage.self, forKey: .usage))
        case "done": self = .done(try c.decode(RuntimeModelResponse.self, forKey: .response))
        case "error": self = .error(try c.decode(RuntimeErrorPayload.self, forKey: .error))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "Unknown event type \(other)")
        }
    }
}

// MARK: - Requests (Swift → runtime)

public enum RuntimeContentPart: Sendable, Equatable, Encodable {
    case text(String)
    case toolCall(id: String, name: String, arguments: [String: JSONValue])
    case toolResult(toolCallId: String, content: String, isError: Bool)

    private enum CodingKeys: String, CodingKey { case type, text, id, name, arguments, toolCallId, content, isError }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .text(let text):
            try c.encode("text", forKey: .type)
            try c.encode(text, forKey: .text)
        case let .toolCall(id, name, arguments):
            try c.encode("tool_call", forKey: .type)
            try c.encode(id, forKey: .id)
            try c.encode(name, forKey: .name)
            try c.encode(arguments, forKey: .arguments)
        case let .toolResult(toolCallId, content, isError):
            try c.encode("tool_result", forKey: .type)
            try c.encode(toolCallId, forKey: .toolCallId)
            try c.encode(content, forKey: .content)
            try c.encode(isError, forKey: .isError)
        }
    }
}

public struct RuntimeMessage: Sendable, Equatable, Encodable {
    public enum Role: String, Encodable, Sendable { case user, assistant }
    public let role: Role
    public let content: [RuntimeContentPart]

    public init(role: Role, content: [RuntimeContentPart]) {
        self.role = role
        self.content = content
    }

    public static func user(_ text: String) -> RuntimeMessage { .init(role: .user, content: [.text(text)]) }
}

public struct RuntimeToolDefinition: Sendable, Equatable, Encodable {
    public let name: String
    public let description: String
    public let inputSchema: [String: JSONValue]

    public init(name: String, description: String, inputSchema: [String: JSONValue]) {
        self.name = name
        self.description = description
        self.inputSchema = inputSchema
    }
}

/// Complexity tier override for model selection (fast: Haiku / Gemini Flash; standard and deep: larger models).
public enum RuntimeComplexityHint: String, Encodable, Sendable, Equatable {
    case fast, standard, deep
}

public struct RuntimeRequestMetadata: Sendable, Equatable, Encodable {
    public let promptVersion: String?
    public let sessionId: String?
    /// Stable UUID shared by every model call, including tool rounds, in one logical request.
    /// The runtime generates one when omitted.
    public let transactionId: String?
    public let contextRefIds: [String]?
    public let complexityHint: RuntimeComplexityHint?
    public let useContext: Bool?
    public let includeSensitive: Bool?
    public let supervision: RuntimeSupervisionLevel?

    public init(promptVersion: String? = nil, sessionId: String? = nil, transactionId: String? = nil,
                contextRefIds: [String]? = nil, complexityHint: RuntimeComplexityHint? = nil,
                useContext: Bool? = nil, includeSensitive: Bool? = nil,
                supervision: RuntimeSupervisionLevel? = nil) {
        self.supervision = supervision
        self.promptVersion = promptVersion
        self.sessionId = sessionId
        self.transactionId = transactionId
        self.contextRefIds = contextRefIds
        self.complexityHint = complexityHint
        self.useContext = useContext
        self.includeSensitive = includeSensitive
    }
}

public struct RuntimeModelRequest: Sendable, Equatable, Encodable {
    public let requestId: String
    public let modelProfile: String
    public let instructions: String?
    public let messages: [RuntimeMessage]
    public let responseSchema: [String: JSONValue]?
    public let tools: [RuntimeToolDefinition]?
    public let maxOutputTokens: Int?
    public let metadata: RuntimeRequestMetadata?

    public init(
        requestId: String = UUID().uuidString,
        modelProfile: String,
        instructions: String? = nil,
        messages: [RuntimeMessage],
        responseSchema: [String: JSONValue]? = nil,
        tools: [RuntimeToolDefinition]? = nil,
        maxOutputTokens: Int? = nil,
        metadata: RuntimeRequestMetadata? = nil
    ) {
        self.requestId = requestId
        self.modelProfile = modelProfile
        self.instructions = instructions
        self.messages = messages
        self.responseSchema = responseSchema
        self.tools = tools
        self.maxOutputTokens = maxOutputTokens
        self.metadata = metadata
    }
}

// MARK: - Envelope

/// A decoded, envelope-validated inbound frame. Params/results stay as `JSONValue` until the
/// receiver decodes them against the method it expects.
public enum RuntimeInboundFrame: Sendable, Equatable {
    case request(id: String, method: RuntimeMethod, params: [String: JSONValue])
    case response(id: String, inReplyTo: String, result: [String: JSONValue])
    case error(id: String, inReplyTo: String?, error: RuntimeErrorPayload)
    case event(id: String, inReplyTo: String, event: RuntimeModelEvent)
}

public enum RuntimeFrameError: Error, Equatable, Sendable {
    case malformed(String)
    case unsupportedVersion
}

public enum RuntimeEnvelopeCodec {
    private struct Raw: Decodable {
        let protocolVersion: Int?
        let id: String?
        let method: String?
        let params: [String: JSONValue]?
        let result: [String: JSONValue]?
        let error: RuntimeErrorPayload?
        let event: RuntimeModelEvent?
        let inReplyTo: String?
    }

    private static let allowedKeys: Set<String> = [
        "protocolVersion", "id", "method", "params", "result", "error", "event", "inReplyTo", "sessionId", "deadlineMs",
    ]

    public static func decode(_ body: Data) throws -> RuntimeInboundFrame {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            throw RuntimeFrameError.malformed("frame is not a JSON object")
        }
        guard Set(object.keys).isSubset(of: allowedKeys) else { throw RuntimeFrameError.malformed("unknown fields") }
        let raw: Raw
        do { raw = try JSONDecoder().decode(Raw.self, from: body) } catch {
            throw RuntimeFrameError.malformed("invalid field types")
        }
        guard raw.protocolVersion == RuntimeProtocol.version else { throw RuntimeFrameError.unsupportedVersion }
        guard let id = raw.id, (1...128).contains(id.count) else { throw RuntimeFrameError.malformed("bad id") }
        let kinds = [raw.method != nil, raw.result != nil, raw.error != nil, raw.event != nil].filter { $0 }.count
        guard kinds == 1 else { throw RuntimeFrameError.malformed("expected exactly one kind") }
        if let methodName = raw.method {
            guard let method = RuntimeMethod(rawValue: methodName), let params = raw.params, raw.inReplyTo == nil else {
                throw RuntimeFrameError.malformed("bad request")
            }
            return .request(id: id, method: method, params: params)
        }
        if raw.params != nil { throw RuntimeFrameError.malformed("only requests carry params") }
        if let error = raw.error { return .error(id: id, inReplyTo: raw.inReplyTo, error: error) }
        guard let inReplyTo = raw.inReplyTo, !inReplyTo.isEmpty else { throw RuntimeFrameError.malformed("missing inReplyTo") }
        if let result = raw.result { return .response(id: id, inReplyTo: inReplyTo, result: result) }
        return .event(id: id, inReplyTo: inReplyTo, event: raw.event!)
    }

    public static func request(id: String, method: RuntimeMethod, params: [String: JSONValue], deadlineMs: Int? = nil) -> JSONValue {
        var frame: [String: JSONValue] = [
            "protocolVersion": .int(RuntimeProtocol.version),
            "id": .string(id),
            "method": .string(method.rawValue),
            "params": .object(params),
        ]
        if let deadlineMs { frame["deadlineMs"] = .int(min(max(deadlineMs, 1), 600_000)) }
        return .object(frame)
    }

    public static func result(inReplyTo: String, result: [String: JSONValue]) -> JSONValue {
        .object([
            "protocolVersion": .int(RuntimeProtocol.version),
            "id": .string(UUID().uuidString),
            "inReplyTo": .string(inReplyTo),
            "result": .object(result),
        ])
    }

    public static func error(inReplyTo: String, error: RuntimeErrorPayload) throws -> JSONValue {
        .object([
            "protocolVersion": .int(RuntimeProtocol.version),
            "id": .string(UUID().uuidString),
            "inReplyTo": .string(inReplyTo),
            "error": try jsonValue(error),
        ])
    }

    public static func frame(_ value: JSONValue) throws -> Data {
        try LengthPrefixedFrame.encode(value)
    }

    /// Converts any Encodable into a JSONValue (used to embed typed params in an envelope).
    public static func jsonValue<T: Encodable>(_ value: T) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
    }

    public static func decodeResult<T: Decodable>(_ type: T.Type, from result: [String: JSONValue]) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: JSONEncoder().encode(result))
        } catch {
            throw RuntimeFrameError.malformed("result does not match \(T.self)")
        }
    }
}
