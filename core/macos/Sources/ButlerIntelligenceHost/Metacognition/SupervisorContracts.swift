import ButlerCore
import CryptoKit
import Foundation

// Swift mirrors of shared/schemas/supervisor/ for what Butler.app produces or consumes (ADR-0020..0023):
// events it emits, approvals it signs, deployments it records, and the stdio envelope. The canonical source is
// the Pydantic models in core/intelligence/supervisor (butler_supervisor.domain); fixtures keep them in step.
// Proposal, finding and experiment mirrors arrive with the review sheet (S7).

/// Canonical JSON the Supervisor hashes: snake_case keys, sorted, no whitespace, unset optionals omitted.
/// Event payloads contain no floats, so Swift and Python produce identical bytes.
public enum SupervisorCanonical {
    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    public static func sha256Hex<T: Encodable>(_ value: T) throws -> String {
        SHA256.hash(data: try encoder().encode(value)).map { String(format: "%02x", $0) }.joined()
    }

    /// RFC 3339 UTC with millisecond precision and a `Z` suffix, so events within one turn order correctly.
    public static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    /// Parses a `timestamp(_:)` string back (nil when it is not one).
    public static func date(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value)
    }
}

public enum SupervisorModelTier: String, Codable, Sendable { case fast, standard, deep }

public struct SupervisorTiersReturned: Codable, Sendable, Equatable {
    public var episodic: Int?
    public var semantic: Int?
    public var procedural: Int?

    public init(episodic: Int? = nil, semantic: Int? = nil, procedural: Int? = nil) {
        self.episodic = episodic
        self.semantic = semantic
        self.procedural = procedural
    }
}

// MARK: - Payloads (shape-only)

public struct ModelCallPayload: Codable, Sendable, Equatable {
    public var method: String
    public var profile: String
    public var provider: String?
    public var model: String?
    public var modelTier: SupervisorModelTier?
    public var promptVersion: String?
    public var bundleVersion: String?
    public var toolRounds: Int
    public var sourceCount: Int
    public var contextRefCount: Int
    public var inputTokens: Int
    public var outputTokens: Int
    public var costMicrosUsd: Int?
    public var latencyMs: Int
    public var firstEventMs: Int?
    public var outcome: String
    public var errorCode: String?
}

public struct TurnReflectionPayload: Codable, Sendable, Equatable {
    public var profile: String
    public var modelTier: SupervisorModelTier?
    public var promptVersion: String?
    public var bundleVersion: String?
    public var memoryTiersQueried: [MemoryTier]
    public var memoryTiersReturned: SupervisorTiersReturned
    public var memoryTiersCited: [MemoryTier]
    public var confidence: RuntimeConfidence?
    public var missing: [RuntimeMissingKind]
    public var citationCoverage: RuntimeTurnReflection.CitationCoverage
    public var cardStatus: RuntimeTurnReflection.CardStatus
    public var lessonOutcome: RuntimeTurnReflection.LessonOutcome
}

public struct UserCorrectionPayload: Codable, Sendable, Equatable {
    public var kind: String
    public var profile: String
    public var modelTier: SupervisorModelTier?
    public var bundleVersion: String?
}

public struct LessonDecidedPayload: Codable, Sendable, Equatable {
    public var decision: String
    public var kind: RuntimeLessonKind
    public var textLength: Int
}

public struct GoalDecidedPayload: Codable, Sendable, Equatable {
    public var decision: String
    public var stepCount: Int
}

public struct MemorySearchPayload: Codable, Sendable, Equatable {
    public var origin: String
    public var tiersRequested: [MemoryTier]
    public var returned: SupervisorTiersReturned
    public var sensitiveDropped: Int
}

public struct ToolProposalPayload: Codable, Sendable, Equatable {
    public var tool: String
    public var status: String
}

public struct EvalRunPayload: Codable, Sendable, Equatable {
    public var suite: String
    public var provider: String
    public var scoreBp: Int
    public var cases: Int
    public var passed: Bool
    public var datasetVersion: String
}

public struct ApprovalDecidedPayload: Codable, Sendable, Equatable {
    public var proposalId: String
    public var proposalVersion: Int
    public var decision: String
    public var approvalClass: String
}

public struct DeploymentRecordedPayload: Codable, Sendable, Equatable {
    public var deploymentId: String
    public var proposalId: String?
    public var action: String
    public var trigger: String
    public var bundleVersion: String
    public var previousBundleVersion: String?
}

public enum SupervisorEventPayload: Sendable, Equatable {
    case modelCall(ModelCallPayload)
    case turnReflection(TurnReflectionPayload)
    case userCorrection(UserCorrectionPayload)
    case lessonDecided(LessonDecidedPayload)
    case goalDecided(GoalDecidedPayload)
    case memorySearch(MemorySearchPayload)
    case toolProposal(ToolProposalPayload)
    case evalRun(EvalRunPayload)
    case approvalDecided(ApprovalDecidedPayload)
    case deploymentRecorded(DeploymentRecordedPayload)

    public var eventType: String {
        switch self {
        case .modelCall: "model.call"
        case .turnReflection: "turn.reflection"
        case .userCorrection: "user.correction"
        case .lessonDecided: "lesson.decided"
        case .goalDecided: "goal.decided"
        case .memorySearch: "memory.search"
        case .toolProposal: "tool.proposal"
        case .evalRun: "eval.run"
        case .approvalDecided: "approval.decided"
        case .deploymentRecorded: "deployment.recorded"
        }
    }

    func encodeValue(to container: inout KeyedEncodingContainer<SupervisorEvent.CodingKeys>) throws {
        switch self {
        case .modelCall(let p): try container.encode(p, forKey: .payload)
        case .turnReflection(let p): try container.encode(p, forKey: .payload)
        case .userCorrection(let p): try container.encode(p, forKey: .payload)
        case .lessonDecided(let p): try container.encode(p, forKey: .payload)
        case .goalDecided(let p): try container.encode(p, forKey: .payload)
        case .memorySearch(let p): try container.encode(p, forKey: .payload)
        case .toolProposal(let p): try container.encode(p, forKey: .payload)
        case .evalRun(let p): try container.encode(p, forKey: .payload)
        case .approvalDecided(let p): try container.encode(p, forKey: .payload)
        case .deploymentRecorded(let p): try container.encode(p, forKey: .payload)
        }
    }

    /// sha256 of the canonical payload JSON (must equal the event's `payload_hash`).
    public func canonicalHash() throws -> String {
        switch self {
        case .modelCall(let p): try SupervisorCanonical.sha256Hex(p)
        case .turnReflection(let p): try SupervisorCanonical.sha256Hex(p)
        case .userCorrection(let p): try SupervisorCanonical.sha256Hex(p)
        case .lessonDecided(let p): try SupervisorCanonical.sha256Hex(p)
        case .goalDecided(let p): try SupervisorCanonical.sha256Hex(p)
        case .memorySearch(let p): try SupervisorCanonical.sha256Hex(p)
        case .toolProposal(let p): try SupervisorCanonical.sha256Hex(p)
        case .evalRun(let p): try SupervisorCanonical.sha256Hex(p)
        case .approvalDecided(let p): try SupervisorCanonical.sha256Hex(p)
        case .deploymentRecorded(let p): try SupervisorCanonical.sha256Hex(p)
        }
    }
}

// MARK: - Event envelope

/// An identity only Butler.app knows, hashed with an installation key; a process-mining case (S2).
public struct SupervisorObjectRef: Codable, Sendable, Equatable, Hashable {
    public enum Kind: String, Codable, Sendable { case session, turn, conversation, lesson, goal }
    public var objectType: Kind
    public var objectId: String

    public init(_ objectType: Kind, _ objectId: String) {
        self.objectType = objectType
        self.objectId = objectId
    }
}

public struct SupervisorEvent: Codable, Sendable, Equatable {
    public var eventId: String
    public var schemaVersion: String = "1"
    public var occurredAt: String
    public var recordedAt: String
    public var actorType: String
    public var actorId: String
    public var subjectType: String?
    public var subjectId: String?
    public var domain: String
    public var workspaceId: String
    public var correlationId: String
    public var causationId: String?
    public var sourceVersion: String?
    public var sensitivity: String
    public var objects: [SupervisorObjectRef] = []
    public var payload: SupervisorEventPayload
    public var payloadHash: String

    enum CodingKeys: String, CodingKey {
        case eventId, schemaVersion, eventType, occurredAt, recordedAt, actorType, actorId, subjectType, subjectId,
             domain, workspaceId, correlationId, causationId, sourceVersion, sensitivity, objects, payload, payloadHash
    }

    /// Builds an event whose `payload_hash` is computed here, so producers cannot get it wrong.
    public init(eventId: String = UUID().uuidString.lowercased(), occurredAt: Date, recordedAt: Date = Date(),
                actorType: String = "butler_app", actorId: String = "butler-app", domain: String = "product_runtime",
                workspaceId: String, correlationId: String, causationId: String? = nil, sourceVersion: String? = nil,
                sensitivity: String = "internal", objects: [SupervisorObjectRef] = [],
                payload: SupervisorEventPayload) throws {
        self.objects = objects
        self.eventId = eventId
        self.occurredAt = SupervisorCanonical.timestamp(occurredAt)
        self.recordedAt = SupervisorCanonical.timestamp(recordedAt)
        self.actorType = actorType
        self.actorId = actorId
        self.domain = domain
        self.workspaceId = workspaceId
        self.correlationId = correlationId
        self.causationId = causationId
        self.sourceVersion = sourceVersion
        self.sensitivity = sensitivity
        self.payload = payload
        self.payloadHash = try payload.canonicalHash()
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        eventId = try c.decode(String.self, forKey: .eventId)
        schemaVersion = try c.decode(String.self, forKey: .schemaVersion)
        occurredAt = try c.decode(String.self, forKey: .occurredAt)
        recordedAt = try c.decode(String.self, forKey: .recordedAt)
        actorType = try c.decode(String.self, forKey: .actorType)
        actorId = try c.decode(String.self, forKey: .actorId)
        subjectType = try c.decodeIfPresent(String.self, forKey: .subjectType)
        subjectId = try c.decodeIfPresent(String.self, forKey: .subjectId)
        domain = try c.decode(String.self, forKey: .domain)
        workspaceId = try c.decode(String.self, forKey: .workspaceId)
        correlationId = try c.decode(String.self, forKey: .correlationId)
        causationId = try c.decodeIfPresent(String.self, forKey: .causationId)
        sourceVersion = try c.decodeIfPresent(String.self, forKey: .sourceVersion)
        sensitivity = try c.decode(String.self, forKey: .sensitivity)
        objects = try c.decodeIfPresent([SupervisorObjectRef].self, forKey: .objects) ?? []
        payloadHash = try c.decode(String.self, forKey: .payloadHash)
        payload = try Self.decodePayload(try c.decode(String.self, forKey: .eventType), from: c)
    }

    private static func decodePayload(_ type: String, from c: KeyedDecodingContainer<CodingKeys>) throws
        -> SupervisorEventPayload {
        switch type {
        case "model.call": .modelCall(try c.decode(ModelCallPayload.self, forKey: .payload))
        case "turn.reflection": .turnReflection(try c.decode(TurnReflectionPayload.self, forKey: .payload))
        case "user.correction": .userCorrection(try c.decode(UserCorrectionPayload.self, forKey: .payload))
        case "lesson.decided": .lessonDecided(try c.decode(LessonDecidedPayload.self, forKey: .payload))
        case "goal.decided": .goalDecided(try c.decode(GoalDecidedPayload.self, forKey: .payload))
        case "memory.search": .memorySearch(try c.decode(MemorySearchPayload.self, forKey: .payload))
        case "tool.proposal": .toolProposal(try c.decode(ToolProposalPayload.self, forKey: .payload))
        case "eval.run": .evalRun(try c.decode(EvalRunPayload.self, forKey: .payload))
        case "approval.decided": .approvalDecided(try c.decode(ApprovalDecidedPayload.self, forKey: .payload))
        case "deployment.recorded": .deploymentRecorded(try c.decode(DeploymentRecordedPayload.self, forKey: .payload))
        default: throw DecodingError.dataCorruptedError(forKey: .eventType, in: c, debugDescription: "unknown event type")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(eventId, forKey: .eventId)
        try c.encode(schemaVersion, forKey: .schemaVersion)
        try c.encode(payload.eventType, forKey: .eventType)
        try c.encode(occurredAt, forKey: .occurredAt)
        try c.encode(recordedAt, forKey: .recordedAt)
        try c.encode(actorType, forKey: .actorType)
        try c.encode(actorId, forKey: .actorId)
        try c.encodeIfPresent(subjectType, forKey: .subjectType)
        try c.encodeIfPresent(subjectId, forKey: .subjectId)
        try c.encode(domain, forKey: .domain)
        try c.encode(workspaceId, forKey: .workspaceId)
        try c.encode(correlationId, forKey: .correlationId)
        try c.encodeIfPresent(causationId, forKey: .causationId)
        try c.encodeIfPresent(sourceVersion, forKey: .sourceVersion)
        try c.encode(sensitivity, forKey: .sensitivity)
        try c.encode(objects, forKey: .objects)
        try payload.encodeValue(to: &c)
        try c.encode(payloadHash, forKey: .payloadHash)
    }

    public var hashIsValid: Bool { (try? payload.canonicalHash()) == payloadHash }
}

// MARK: - Governance records (signed and recorded by Butler.app only)

public struct SupervisorApprovalDecision: Codable, Sendable, Equatable {
    public var approvalId: String
    public var proposalId: String
    public var proposalVersion: Int
    public var approvalClass: String
    public var diffHash: String
    public var reviewerId: String
    public var reviewerRole: String
    public var decision: String
    public var rationale: String
    public var decidedAt: String
    public var expiresAt: String
    public var authenticationReference: String
    /// Lowercase hex SHA-256 of the raw 32-byte Ed25519 public key (`SupervisorApprovalKey.keyID`).
    public var signingKeyId: String
    public var signature: String
    /// The workspace the decision is for, inside the signature. Every decision Butler signs names it; nil only
    /// when reading one signed before it was bound (the encoder then leaves it out, as Python does).
    public var workspaceId: String?

    /// Exactly what Butler.app signs: every field except `signature`, canonical JSON.
    public func signingPayload() throws -> Data {
        var unsigned = try JSONSerialization.jsonObject(with: SupervisorCanonical.encoder().encode(self)) as? [String: Any]
        unsigned?.removeValue(forKey: "signature")
        return try JSONSerialization.data(withJSONObject: unsigned ?? [:], options: [.sortedKeys, .withoutEscapingSlashes])
    }
}

/// How an approval names the key that signed it; the Supervisor derives the same id from the public key it was
/// given at hello (`butler_supervisor.domain.governance.signing_key_id`).
public enum SupervisorApprovalKey {
    public static func keyID(publicKey: Data) -> String {
        SHA256.hash(data: publicKey).map { String(format: "%02x", $0) }.joined()  // the raw bytes, not JSON
    }
}

public struct SupervisorDeploymentRecord: Codable, Sendable, Equatable {
    public var deploymentId: String
    public var workspaceId: String
    public var proposalId: String?
    public var proposalVersion: Int?
    public var approvalId: String?
    public var approvedDiffHash: String?
    public var action: String
    public var trigger: String
    public var environment: String
    public var previousVersion: String
    public var deployedVersion: String
    public var deployedBy: String
    public var deployedAt: String
    public var healthStatus: String
    public var rollbackTarget: String
    public var rollbackStatus: String?

    /// A promotion (trigger approval) or a rollback (guardrail or manual); Butler.app is always the deployer.
    public init(deploymentId: String, workspaceId: String, proposalId: String?, proposalVersion: Int?,
                approvalId: String?, approvedDiffHash: String?, action: String, trigger: String,
                previousVersion: String, deployedVersion: String, deployedAt: String, healthStatus: String,
                rollbackTarget: String, rollbackStatus: String? = nil) {
        self.deploymentId = deploymentId
        self.workspaceId = workspaceId
        self.proposalId = proposalId
        self.proposalVersion = proposalVersion
        self.approvalId = approvalId
        self.approvedDiffHash = approvedDiffHash
        self.action = action
        self.trigger = trigger
        self.environment = "local"
        self.previousVersion = previousVersion
        self.deployedVersion = deployedVersion
        self.deployedBy = "butler_app"
        self.deployedAt = deployedAt
        self.healthStatus = healthStatus
        self.rollbackTarget = rollbackTarget
        self.rollbackStatus = rollbackStatus
    }
}

// MARK: - Stdio envelope

public struct SupervisorProtocolError: Codable, Sendable, Equatable {
    public enum Code: String, Codable, Sendable {
        case invalidRequest = "invalid_request", unsupportedVersion = "unsupported_version", notAllowed = "not_allowed"
        case budgetExhausted = "budget_exhausted", storeError = "store_error", notFound = "not_found", conflict
        case internalError = "internal"
    }
    public var code: Code
    public var message: String
    public var retryable: Bool

    public init(code: Code, message: String, retryable: Bool = false) {
        self.code = code
        self.message = message
        self.retryable = retryable
    }
}

public struct SupervisorEnvelope: Codable, Sendable, Equatable {
    public static let protocolVersion = 1
    /// Every method in SupervisorProtocol.schema.json. There is deliberately none that approves or promotes.
    public static let methods: Set<String> = [
        "supervisor.hello", "supervisor.ingest", "supervisor.status", "supervisor.reflect",
        "supervisor.proposals.list", "supervisor.proposal.show", "supervisor.experiment.run",
        "supervisor.approval.record", "supervisor.deployment.record", "supervisor.memory.apply",
        "supervisor.bundle.get", "supervisor.maintain", "supervisor.shutdown",
        "host.model.generate", "host.approval.request", "host.rollback.request",
    ]

    public var protocolVersion: Int
    public var id: String
    public var method: String?
    public var params: [String: JSONValue]?
    public var result: [String: JSONValue]?
    public var error: SupervisorProtocolError?
    public var inReplyTo: String?

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case protocolVersion, id, method, params, result, error, inReplyTo
    }

    public init(protocolVersion: Int = Self.protocolVersion, id: String, method: String? = nil,
                params: [String: JSONValue]? = nil, result: [String: JSONValue]? = nil,
                error: SupervisorProtocolError? = nil, inReplyTo: String? = nil) {
        self.protocolVersion = protocolVersion
        self.id = id
        self.method = method
        self.params = params
        self.result = result
        self.error = error
        self.inReplyTo = inReplyTo
    }

    /// Fails closed: unknown keys and unknown methods are rejected (the Supervisor is untrusted).
    public init(from decoder: Decoder) throws {
        try rejectUnknownKeys(decoder, allowed: Set(CodingKeys.allCases.map(\.rawValue)))
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let method = try c.decodeIfPresent(String.self, forKey: .method)
        if let method, !Self.methods.contains(method) {
            throw DecodingError.dataCorruptedError(forKey: .method, in: c, debugDescription: "unknown method")
        }
        self.init(protocolVersion: try c.decode(Int.self, forKey: .protocolVersion), id: try c.decode(String.self, forKey: .id),
                  method: method, params: try c.decodeIfPresent([String: JSONValue].self, forKey: .params),
                  result: try c.decodeIfPresent([String: JSONValue].self, forKey: .result),
                  error: try c.decodeIfPresent(SupervisorProtocolError.self, forKey: .error),
                  inReplyTo: try c.decodeIfPresent(String.self, forKey: .inReplyTo))
    }

    /// Request/reply shape rules from SupervisorProtocol.schema.json.
    public var isWellFormed: Bool {
        guard protocolVersion == Self.protocolVersion, !id.isEmpty else { return false }
        if method != nil { return params != nil && result == nil && error == nil && inReplyTo == nil }
        return inReplyTo != nil && ((result == nil) != (error == nil))
    }
}
