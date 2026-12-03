import Foundation

/// Swift mirror of `shared/bridge/payloads/WorkflowDraft.schema.json`: the `workflow_draft` payload
/// Chrome sends when the user saves a Building-mode recording. Decoding is strict so it
/// matches the schema: unknown keys are rejected and `path` must be present (it may be null).
public struct WorkflowDraft: Codable, Equatable, Identifiable, Sendable {
    public static let maxSteps = 40
    public static let maxNameLength = 60
    public static let maxIDLength = 64

    public var id: String { draftId }
    public var draftId: String
    public var name: String
    public var createdAtMs: Int64
    public var steps: [BrowserStep]

    enum CodingKeys: String, CodingKey, CaseIterable {
        case draftId, name, createdAtMs, steps
    }

    public init(draftId: String, name: String, createdAtMs: Int64, steps: [BrowserStep]) {
        self.draftId = draftId
        self.name = name
        self.createdAtMs = createdAtMs
        self.steps = steps
    }

    public init(from decoder: Decoder) throws {
        try StrictKeys.check(decoder, allowed: CodingKeys.allCases.map(\.rawValue))
        let c = try decoder.container(keyedBy: CodingKeys.self)
        draftId = try c.decode(String.self, forKey: .draftId)
        name = try c.decode(String.self, forKey: .name)
        createdAtMs = try c.decode(Int64.self, forKey: .createdAtMs)
        steps = try c.decode([BrowserStep].self, forKey: .steps)
        try validate()
    }

    /// Enforces the schema's length, count and range rules that Codable cannot express.
    public func validate() throws {
        try WorkflowDraftError.require(!draftId.isEmpty && draftId.count <= Self.maxIDLength, "draftId")
        try WorkflowDraftError.require(!name.isEmpty && name.count <= Self.maxNameLength, "name")
        try WorkflowDraftError.require(createdAtMs >= 0, "createdAtMs")
        try WorkflowDraftError.require((1...Self.maxSteps).contains(steps.count), "steps")
        try steps.forEach { try $0.validate() }
    }

    /// Decodes and validates a bridge envelope payload.
    public static func decode(payload: [String: JSONValue]) throws -> WorkflowDraft {
        try JSONDecoder().decode(WorkflowDraft.self, from: JSONEncoder().encode(payload))
    }
}

/// One structural step: where the user was and what kind of control they used. Never text.
public struct BrowserStep: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case visit
        case click
        case switchTab = "switch-tab"
        case switchWindow = "switch-window"
    }

    public var stepId: String
    public var at: Int64
    public var kind: Kind
    public var site: String
    public var path: String?
    public var target: String?

    enum CodingKeys: String, CodingKey, CaseIterable {
        case stepId, at, kind, site, path, target
    }

    public init(stepId: String, at: Int64, kind: Kind, site: String, path: String?, target: String? = nil) {
        self.stepId = stepId
        self.at = at
        self.kind = kind
        self.site = site
        self.path = path
        self.target = target
    }

    public init(from decoder: Decoder) throws {
        try StrictKeys.check(decoder, allowed: CodingKeys.allCases.map(\.rawValue))
        let c = try decoder.container(keyedBy: CodingKeys.self)
        stepId = try c.decode(String.self, forKey: .stepId)
        at = try c.decode(Int64.self, forKey: .at)
        kind = try c.decode(Kind.self, forKey: .kind)
        site = try c.decode(String.self, forKey: .site)
        // Required but nullable: a missing key is an error, an explicit null is fine.
        path = try c.decode(String?.self, forKey: .path)
        target = try c.decodeIfPresent(String.self, forKey: .target)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(stepId, forKey: .stepId)
        try c.encode(at, forKey: .at)
        try c.encode(kind, forKey: .kind)
        try c.encode(site, forKey: .site)
        try c.encode(path, forKey: .path)
        try c.encodeIfPresent(target, forKey: .target)
    }

    func validate() throws {
        try WorkflowDraftError.require(!stepId.isEmpty && stepId.count <= WorkflowDraft.maxIDLength, "steps.stepId")
        try WorkflowDraftError.require(at >= 0, "steps.at")
        try WorkflowDraftError.require(!site.isEmpty && site.count <= 40, "steps.site")
        try WorkflowDraftError.require((path?.count ?? 0) <= 120, "steps.path")
        if let target { try WorkflowDraftError.require(!target.isEmpty && target.count <= 24, "steps.target") }
    }
}

/// Swift mirror of `shared/bridge/payloads/WorkflowDraftAck.schema.json`.
public struct WorkflowDraftAck: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable { case accepted, rejected }

    public enum Reason: String, Codable, Sendable {
        case invalidPayload = "invalid_payload"
        case paused
        case storageFailed = "storage_failed"

        /// Chrome may resend after these; an invalid payload will never succeed.
        public var retryable: Bool { self != .invalidPayload }
    }

    public var draftId: String
    public var status: Status
    public var reason: Reason?

    enum CodingKeys: String, CodingKey, CaseIterable {
        case draftId, status, reason
    }

    public static func accepted(_ draftId: String) -> WorkflowDraftAck {
        WorkflowDraftAck(draftId: draftId, status: .accepted, reason: nil)
    }

    public static func rejected(_ draftId: String, _ reason: Reason) -> WorkflowDraftAck {
        WorkflowDraftAck(draftId: draftId, status: .rejected, reason: reason)
    }

    public init(draftId: String, status: Status, reason: Reason?) {
        // The schema needs a non-empty id of at most 64 characters, even for garbage input.
        let clipped = String(draftId.prefix(WorkflowDraft.maxIDLength))
        self.draftId = clipped.isEmpty ? "unknown" : clipped
        self.status = status
        self.reason = reason
    }

    public init(from decoder: Decoder) throws {
        try StrictKeys.check(decoder, allowed: CodingKeys.allCases.map(\.rawValue))
        let c = try decoder.container(keyedBy: CodingKeys.self)
        draftId = try c.decode(String.self, forKey: .draftId)
        status = try c.decode(Status.self, forKey: .status)
        reason = try c.decodeIfPresent(Reason.self, forKey: .reason)
        try WorkflowDraftError.require(!draftId.isEmpty && draftId.count <= WorkflowDraft.maxIDLength, "draftId")
        // Schema if/then/else: a reason exactly when rejected.
        try WorkflowDraftError.require((status == .rejected) == (reason != nil), "reason")
    }

    /// Payload for a `workflow_draft_ack` envelope.
    public func payload() -> [String: JSONValue] {
        var body: [String: JSONValue] = ["draftId": .string(draftId), "status": .string(status.rawValue)]
        if let reason { body["reason"] = .string(reason.rawValue) }
        return body
    }
}

/// Where accepted drafts are kept. `EncryptedStore` implements it; tests use a fake.
public protocol WorkflowDraftSink: Sendable {
    /// Saving the same `draftId` twice replaces it, so resends are safe.
    func saveWorkflowDraft(_ draft: WorkflowDraft) async throws
}

public struct WorkflowDraftError: Error, Equatable, Sendable {
    public let field: String

    static func require(_ condition: Bool, _ field: String) throws {
        if !condition { throw WorkflowDraftError(field: field) }
    }
}

/// Rejects keys a schema with `additionalProperties: false` would reject.
enum StrictKeys {
    private struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    static func check(_ decoder: Decoder, allowed: [String]) throws {
        let keys = try decoder.container(keyedBy: AnyKey.self).allKeys.map(\.stringValue)
        let unknown = Set(keys).subtracting(allowed)
        if let first = unknown.sorted().first {
            throw WorkflowDraftError(field: first)
        }
    }
}
