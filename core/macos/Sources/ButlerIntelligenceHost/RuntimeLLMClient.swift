import ButlerCore
import Foundation

/// `LLMClientPort` served by the intelligence runtime (P5.5). Each task names a profile, so the
/// runtime picks the model by complexity: summaries go to the fast tier (Haiku / Gemini Flash),
/// extraction, drafting and critique to the standard tier. Prompts are versioned in the runtime;
/// this client sends only the person's material and the expected output shape.
public struct RuntimeLLMClient: LLMClientPort {
    public enum ClientError: Error, Equatable, Sendable {
        case emptyResponse
        case missingSourceTraceability
        case malformedStructuredOutput
    }

    public typealias ConnectionProvider = @Sendable () async throws -> RuntimeConnection

    private let connection: ConnectionProvider
    private let timeout: Duration

    public init(timeout: Duration = .seconds(120), connection: @escaping ConnectionProvider) {
        self.connection = connection
        self.timeout = timeout
    }

    public init(supervisor: RuntimeSupervisor, timeout: Duration = .seconds(120)) {
        self.init(timeout: timeout) { try await supervisor.activeConnection() }
    }

    public func summarize(text: String) async throws -> String {
        try await generateText(profile: "summarize.fast", userText: text, maxOutputTokens: 400)
    }

    public func extractStructuredFacts(noteText: String, sourceID: String) async throws -> StructuredMeetingExtraction {
        let numbered = noteText.components(separatedBy: .newlines).enumerated()
            .map { "L\($0.offset + 1): \($0.element)" }.joined(separator: "\n")
        let userText = "Source id: \(sourceID)\nUse this source id in every source_span.\n\nNumbered note:\n\(numbered)"
        let output = try await structured(profile: "extract.structured", userText: userText, schema: Self.extractionSchema)
        let extraction: StructuredMeetingExtraction
        do {
            extraction = try JSONDecoder().decode(StructuredMeetingExtraction.self, from: JSONEncoder().encode(JSONValue.object(output)))
        } catch {
            throw ClientError.malformedStructuredOutput
        }
        guard extraction.hasCompleteSourceTraceability else { throw ClientError.missingSourceTraceability }
        return extraction
    }

    public func draftProjectUpdate(extraction: StructuredMeetingExtraction, templateHint: String?) async throws -> String {
        let facts = String(decoding: try JSONEncoder().encode(extraction), as: UTF8.self)
        let hint = templateHint.map { "\nFollow this template: \($0)" } ?? ""
        return try await generateText(profile: "draft.standard",
                              userText: "Write a 2-3 sentence project status update.\(hint)\n\nVerified facts:\n\(facts)",
                              maxOutputTokens: 600)
    }

    public func critiqueDraft(draft: String, extraction: StructuredMeetingExtraction) async throws -> [String] {
        let facts = String(decoding: try JSONEncoder().encode(extraction), as: UTF8.self)
        let output = try await structured(profile: "critique.standard",
                                          userText: "Draft:\n\(draft)\n\nVerified facts:\n\(facts)",
                                          schema: Self.critiqueSchema)
        guard case .array(let issues)? = output["issues"] else { throw ClientError.malformedStructuredOutput }
        return issues.compactMap(\.stringValue)
    }

    // MARK: - Calls

    private func generateText(profile: String, userText: String, maxOutputTokens: Int) async throws -> String {
        let request = RuntimeModelRequest(modelProfile: profile, messages: [.user(userText)], maxOutputTokens: maxOutputTokens)
        let response = try await connection().generate(request, timeout: timeout)
        guard let content = response.content?.trimmingCharacters(in: .whitespacesAndNewlines), !content.isEmpty else {
            throw ClientError.emptyResponse
        }
        return content
    }

    private func structured(profile: String, userText: String, schema: [String: JSONValue]) async throws -> [String: JSONValue] {
        let request = RuntimeModelRequest(modelProfile: profile, messages: [.user(userText)], responseSchema: schema)
        // The runtime and RuntimeResponseValidator both validate against `schema` before this returns.
        guard let output = try await connection().generate(request, timeout: timeout).structuredOutput else {
            throw ClientError.emptyResponse
        }
        return output
    }

    // MARK: - Schemas

    static let critiqueSchema: [String: JSONValue] = [
        "type": .string("object"),
        "required": .array([.string("issues")]),
        "additionalProperties": .bool(false),
        "properties": .object(["issues": .object(["type": .string("array"), "items": .object(["type": .string("string")])])]),
    ]

    static let extractionSchema: [String: JSONValue] = {
        let span: JSONValue = .object([
            "type": .string("object"),
            "required": .array(["source_id", "line_number", "quoted_text"].map { .string($0) }),
            "additionalProperties": .bool(false),
            "properties": .object([
                "source_id": .object(["type": .string("string")]),
                "line_number": .object(["type": .string("integer")]),
                "quoted_text": .object(["type": .string("string")]),
            ]),
        ])
        func facts(_ category: String) -> JSONValue {
            .object(["type": .string("array"), "items": .object([
                "type": .string("object"),
                "required": .array(["category", "value", "source_span"].map { .string($0) }),
                "additionalProperties": .bool(false),
                "properties": .object([
                    "category": .object(["type": .string("string"), "enum": .array([.string(category)])]),
                    "value": .object(["type": .string("string")]),
                    "source_span": span,
                ]),
            ])])
        }
        return [
            "type": .string("object"),
            "required": .array(["project_name", "status", "owner", "due_date", "decisions", "risks", "action_items"].map { .string($0) }),
            "additionalProperties": .bool(false),
            "properties": .object([
                "project_name": .object(["type": .string("string")]),
                "status": .object(["type": .string("string"),
                                   "enum": .array(["Not started", "In progress", "Blocked", "Completed"].map { .string($0) })]),
                "owner": .object(["type": .array([.string("string"), .string("null")])]),
                "due_date": .object(["type": .array([.string("string"), .string("null")])]),
                "decisions": facts("decision"),
                "risks": facts("risk"),
                "action_items": facts("action_item"),
            ]),
        ]
    }()
}
