import ButlerCore
import Foundation

/// Host-side validation of everything the runtime returns (security review M1). The runtime is
/// untrusted: a result that does not match the request that was sent is a protocol violation.
public enum RuntimeResponseValidator {
    public static let maxToolCalls = 32
    public static let maxIdLength = 128

    public static func isValidToolName(_ name: String) -> Bool {
        guard (1...64).contains(name.count) else { return false }
        let segments = name.split(separator: ".", omittingEmptySubsequences: false)
        let lower = Set("abcdefghijklmnopqrstuvwxyz")
        let rest = lower.union("0123456789_")
        return segments.allSatisfy { segment in
            guard let first = segment.first, lower.contains(first) else { return false }
            return segment.allSatisfy { rest.contains($0) }
        }
    }

    public static func validate(_ response: RuntimeModelResponse, for request: RuntimeModelRequest) throws {
        guard response.requestId == request.requestId else { throw violation("result is for another request") }
        guard response.toolCalls.count <= maxToolCalls else { throw violation("too many tool calls") }
        let offered = Set(request.tools?.map(\.name) ?? [])
        for call in response.toolCalls {
            guard (1...maxIdLength).contains(call.id.count), isValidToolName(call.name) else {
                throw violation("malformed tool call")
            }
            guard offered.contains(call.name) else { throw violation("tool call was not offered") }
        }
        if !response.toolCalls.isEmpty && [.length, .refusal].contains(response.finishReason) {
            throw violation("truncated or declined turn proposed tools")
        }
        switch (request.responseSchema, response.structuredOutput) {
        case (nil, nil):
            break
        case (nil, .some):
            throw violation("structured output was not requested")
        case (.some, nil):
            guard [.refusal, .cancelled].contains(response.finishReason) else { throw violation("structured output missing") }
        case let (.some(schema), .some(output)):
            do {
                try JSONSchemaValidator.validate(payload: .object(output), against: schema)
            } catch {
                throw violation("structured output does not match the schema")
            }
        }
    }

    /// Streamed tool-call deltas are display-only, but must still name an offered tool.
    public static func validate(_ event: RuntimeModelEvent, for request: RuntimeModelRequest) throws {
        if case .toolCallDelta(let id, let name, _) = event {
            guard (1...maxIdLength).contains(id.count) else { throw violation("malformed tool call delta") }
            if let name, !(isValidToolName(name) && (request.tools ?? []).contains { $0.name == name }) {
                throw violation("tool call delta names a tool that was not offered")
            }
        }
    }

    private static func violation(_ reason: String) -> RuntimeHostError {
        .protocolViolation(reason)
    }
}
