import Foundation

// MARK: - Strict Coding Key Helper

struct AnyCodingKey: CodingKey, Hashable {
    var stringValue: String
    var intValue: Int?

    init?(stringValue: String) {
        self.stringValue = stringValue
        self.intValue = nil
    }

    init?(intValue: Int) {
        self.stringValue = "\(intValue)"
        self.intValue = intValue
    }
}

func rejectUnknownKeys(in decoder: Decoder, allowed: Set<String>, context: String) throws {
    let raw = try decoder.container(keyedBy: AnyCodingKey.self)
    for key in raw.allKeys where !allowed.contains(key.stringValue) {
        throw DecodingError.dataCorrupted(
            DecodingError.Context(
                codingPath: decoder.codingPath + [key],
                debugDescription: "Unknown key '\(key.stringValue)' in \(context)"
            )
        )
    }
}

private func nonEmptyError(_ key: CodingKey, in path: [CodingKey], message: String) -> DecodingError {
    DecodingError.dataCorrupted(
        DecodingError.Context(codingPath: path + [key], debugDescription: message)
    )
}

// MARK: - Typed Bridge Payloads

public struct HelloPayload: Sendable, Codable, Equatable {
    public enum Client: String, Sendable, Codable, Equatable {
        case chromeExtension = "chrome-extension"
        case vscodeExtension = "vscode-extension"
        case macosHost = "macos-host"
    }

    public var client: Client

    enum CodingKeys: String, CodingKey, CaseIterable {
        case client
    }

    public init(client: Client) {
        self.client = client
    }

    public init(from decoder: Decoder) throws {
        try rejectUnknownKeys(in: decoder, allowed: Set(CodingKeys.allCases.map(\.rawValue)), context: "HelloPayload")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.client = try c.decode(Client.self, forKey: .client)
    }
}

public struct HelloAckPayload: Sendable, Codable, Equatable {
    public var enabled: Bool?
    public var learningEnabled: Bool?
    public var consentGeneration: Int?
    public var supportedVersions: [Int]?

    enum CodingKeys: String, CodingKey, CaseIterable {
        case enabled
        case learningEnabled
        case consentGeneration
        case supportedVersions
    }

    public init(
        enabled: Bool? = nil,
        learningEnabled: Bool? = nil,
        consentGeneration: Int? = nil,
        supportedVersions: [Int]? = nil
    ) {
        self.enabled = enabled
        self.learningEnabled = learningEnabled
        self.consentGeneration = consentGeneration
        self.supportedVersions = supportedVersions
    }

    public init(from decoder: Decoder) throws {
        try rejectUnknownKeys(in: decoder, allowed: Set(CodingKeys.allCases.map(\.rawValue)), context: "HelloAckPayload")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled)
        let learningEnabled = try c.decodeIfPresent(Bool.self, forKey: .learningEnabled)
        let consentGeneration = try c.decodeIfPresent(Int.self, forKey: .consentGeneration)
        let supportedVersions = try c.decodeIfPresent([Int].self, forKey: .supportedVersions)

        if let consentGeneration, consentGeneration < 0 {
            throw nonEmptyError(CodingKeys.consentGeneration, in: c.codingPath, message: "consentGeneration must be >= 0")
        }
        if let supportedVersions {
            guard !supportedVersions.isEmpty, supportedVersions.allSatisfy({ $0 >= 1 }) else {
                throw nonEmptyError(CodingKeys.supportedVersions, in: c.codingPath, message: "supportedVersions must be non-empty positive integers")
            }
        }

        let hasConsent = enabled != nil && learningEnabled != nil && consentGeneration != nil
        let hasVersions = supportedVersions != nil
        guard hasConsent || hasVersions else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: c.codingPath,
                    debugDescription: "HelloAckPayload requires consent triplet or supportedVersions"
                )
            )
        }
        self.enabled = enabled
        self.learningEnabled = learningEnabled
        self.consentGeneration = consentGeneration
        self.supportedVersions = supportedVersions
    }
}

public struct ContextEventPayload: Sendable, Codable, Equatable {
    public var rootKey: String
    public var contextKey: String
    public var origin: String?
    public var normalizedPath: String?
    public var domVersion: Int
    public var isFocused: Bool
    public var selectionText: String?
    public var noteText: String?
    public var url: String?

    enum CodingKeys: String, CodingKey, CaseIterable {
        case rootKey
        case contextKey
        case origin
        case normalizedPath
        case domVersion
        case isFocused
        case selectionText
        case noteText
        case url
    }

    public init(
        rootKey: String,
        contextKey: String,
        origin: String? = nil,
        normalizedPath: String? = nil,
        domVersion: Int,
        isFocused: Bool,
        selectionText: String? = nil,
        noteText: String? = nil,
        url: String? = nil
    ) {
        self.rootKey = rootKey
        self.contextKey = contextKey
        self.origin = origin
        self.normalizedPath = normalizedPath
        self.domVersion = domVersion
        self.isFocused = isFocused
        self.selectionText = selectionText
        self.noteText = noteText
        self.url = url
    }

    public init(from decoder: Decoder) throws {
        try rejectUnknownKeys(in: decoder, allowed: Set(CodingKeys.allCases.map(\.rawValue)), context: "ContextEventPayload")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rootKey = try c.decode(String.self, forKey: .rootKey)
        let contextKey = try c.decode(String.self, forKey: .contextKey)
        let origin = try c.decodeIfPresent(String.self, forKey: .origin)
        let normalizedPath = try c.decodeIfPresent(String.self, forKey: .normalizedPath)
        let domVersion = try c.decode(Int.self, forKey: .domVersion)
        let isFocused = try c.decode(Bool.self, forKey: .isFocused)
        let selectionText = try c.decodeIfPresent(String.self, forKey: .selectionText)
        let noteText = try c.decodeIfPresent(String.self, forKey: .noteText)
        let url = try c.decodeIfPresent(String.self, forKey: .url)

        guard !rootKey.isEmpty else {
            throw nonEmptyError(CodingKeys.rootKey, in: c.codingPath, message: "rootKey must be non-empty")
        }
        guard !contextKey.isEmpty else {
            throw nonEmptyError(CodingKeys.contextKey, in: c.codingPath, message: "contextKey must be non-empty")
        }
        if let origin, origin.isEmpty {
            throw nonEmptyError(CodingKeys.origin, in: c.codingPath, message: "origin must be non-empty when present")
        }
        if let url, url.isEmpty {
            throw nonEmptyError(CodingKeys.url, in: c.codingPath, message: "url must be non-empty when present")
        }
        guard domVersion >= 0 else {
            throw nonEmptyError(CodingKeys.domVersion, in: c.codingPath, message: "domVersion must be >= 0")
        }

        self.rootKey = rootKey
        self.contextKey = contextKey
        self.origin = origin
        self.normalizedPath = normalizedPath
        self.domVersion = domVersion
        self.isFocused = isFocused
        self.selectionText = selectionText
        self.noteText = noteText
        self.url = url
    }
}

public struct CandidateOfferPayload: Sendable, Codable, Equatable {
    public var candidateId: String
    public var targetSummary: String
    public var targetKind: Candidate.TargetKind
    public var targetRef: String
    public var reason: String
    public var expiresAtMs: Int64
    public var allowedAction: Candidate.AllowedAction

    enum CodingKeys: String, CodingKey, CaseIterable {
        case candidateId
        case targetSummary
        case targetKind
        case targetRef
        case reason
        case expiresAtMs
        case allowedAction
    }

    public init(
        candidateId: String,
        targetSummary: String,
        targetKind: Candidate.TargetKind,
        targetRef: String,
        reason: String,
        expiresAtMs: Int64,
        allowedAction: Candidate.AllowedAction
    ) {
        self.candidateId = candidateId
        self.targetSummary = targetSummary
        self.targetKind = targetKind
        self.targetRef = targetRef
        self.reason = reason
        self.expiresAtMs = expiresAtMs
        self.allowedAction = allowedAction
    }

    public init(from decoder: Decoder) throws {
        try rejectUnknownKeys(in: decoder, allowed: Set(CodingKeys.allCases.map(\.rawValue)), context: "CandidateOfferPayload")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let candidateId = try c.decode(String.self, forKey: .candidateId)
        let targetSummary = try c.decode(String.self, forKey: .targetSummary)
        let targetKind = try c.decode(Candidate.TargetKind.self, forKey: .targetKind)
        let targetRef = try c.decode(String.self, forKey: .targetRef)
        let reason = try c.decode(String.self, forKey: .reason)
        let expiresAtMs = try c.decode(Int64.self, forKey: .expiresAtMs)
        let allowedAction = try c.decode(Candidate.AllowedAction.self, forKey: .allowedAction)

        for (key, value) in [
            (CodingKeys.candidateId, candidateId),
            (.targetSummary, targetSummary),
            (.targetRef, targetRef),
            (.reason, reason)
        ] where value.isEmpty {
            throw nonEmptyError(key, in: c.codingPath, message: "\(key.rawValue) must be non-empty")
        }
        guard expiresAtMs >= 0 else {
            throw nonEmptyError(CodingKeys.expiresAtMs, in: c.codingPath, message: "expiresAtMs must be >= 0")
        }

        self.candidateId = candidateId
        self.targetSummary = targetSummary
        self.targetKind = targetKind
        self.targetRef = targetRef
        self.reason = reason
        self.expiresAtMs = expiresAtMs
        self.allowedAction = allowedAction
    }
}

public struct CandidateClearPayload: Sendable, Codable, Equatable {
    public var reason: String

    enum CodingKeys: String, CodingKey, CaseIterable {
        case reason
    }

    public init(reason: String) {
        self.reason = reason
    }

    public init(from decoder: Decoder) throws {
        try rejectUnknownKeys(in: decoder, allowed: Set(CodingKeys.allCases.map(\.rawValue)), context: "CandidateClearPayload")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let reason = try c.decode(String.self, forKey: .reason)
        guard !reason.isEmpty else {
            throw nonEmptyError(CodingKeys.reason, in: c.codingPath, message: "reason must be non-empty")
        }
        self.reason = reason
    }
}

public struct PreviewDecisionPayload: Sendable, Codable, Equatable {
    public var choice: PreviewChoice
    public var candidateId: String?

    enum CodingKeys: String, CodingKey, CaseIterable {
        case choice
        case candidateId
    }

    public init(choice: PreviewChoice, candidateId: String? = nil) {
        self.choice = choice
        self.candidateId = candidateId
    }

    public init(from decoder: Decoder) throws {
        try rejectUnknownKeys(in: decoder, allowed: Set(CodingKeys.allCases.map(\.rawValue)), context: "PreviewDecisionPayload")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let choice = try c.decode(PreviewChoice.self, forKey: .choice)
        let candidateId = try c.decodeIfPresent(String.self, forKey: .candidateId)
        if let candidateId, candidateId.isEmpty {
            throw nonEmptyError(CodingKeys.candidateId, in: c.codingPath, message: "candidateId must be non-empty when present")
        }
        self.choice = choice
        self.candidateId = candidateId
    }
}

public struct ExecuteActionPayload: Sendable, Codable, Equatable {
    public var candidateId: String

    enum CodingKeys: String, CodingKey, CaseIterable {
        case candidateId
    }

    public init(candidateId: String) {
        self.candidateId = candidateId
    }

    public init(from decoder: Decoder) throws {
        try rejectUnknownKeys(in: decoder, allowed: Set(CodingKeys.allCases.map(\.rawValue)), context: "ExecuteActionPayload")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let candidateId = try c.decode(String.self, forKey: .candidateId)
        guard !candidateId.isEmpty else {
            throw nonEmptyError(CodingKeys.candidateId, in: c.codingPath, message: "candidateId must be non-empty")
        }
        self.candidateId = candidateId
    }
}

public struct ActionResultPayload: Sendable, Codable, Equatable {
    public var candidateId: String
    public var status: OpenResult.Status
    public var butlerInitiated: Bool

    enum CodingKeys: String, CodingKey, CaseIterable {
        case candidateId
        case status
        case butlerInitiated
    }

    public init(candidateId: String, status: OpenResult.Status, butlerInitiated: Bool) {
        self.candidateId = candidateId
        self.status = status
        self.butlerInitiated = butlerInitiated
    }

    public init(from decoder: Decoder) throws {
        try rejectUnknownKeys(in: decoder, allowed: Set(CodingKeys.allCases.map(\.rawValue)), context: "ActionResultPayload")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.candidateId = try c.decode(String.self, forKey: .candidateId)
        self.status = try c.decode(OpenResult.Status.self, forKey: .status)
        self.butlerInitiated = try c.decode(Bool.self, forKey: .butlerInitiated)
    }
}

public struct ConsentUpdatePayload: Sendable, Codable, Equatable {
    public var enabled: Bool?
    public var learningEnabled: Bool?
    public var consentGeneration: Int?

    enum CodingKeys: String, CodingKey, CaseIterable {
        case enabled
        case learningEnabled
        case consentGeneration
    }

    public init(enabled: Bool? = nil, learningEnabled: Bool? = nil, consentGeneration: Int? = nil) {
        self.enabled = enabled
        self.learningEnabled = learningEnabled
        self.consentGeneration = consentGeneration
    }

    public init(from decoder: Decoder) throws {
        try rejectUnknownKeys(in: decoder, allowed: Set(CodingKeys.allCases.map(\.rawValue)), context: "ConsentUpdatePayload")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled)
        let learningEnabled = try c.decodeIfPresent(Bool.self, forKey: .learningEnabled)
        let consentGeneration = try c.decodeIfPresent(Int.self, forKey: .consentGeneration)
        if let consentGeneration, consentGeneration < 0 {
            throw nonEmptyError(CodingKeys.consentGeneration, in: c.codingPath, message: "consentGeneration must be >= 0")
        }
        guard enabled != nil || learningEnabled != nil || consentGeneration != nil else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: c.codingPath,
                    debugDescription: "ConsentUpdatePayload requires at least one field"
                )
            )
        }
        self.enabled = enabled
        self.learningEnabled = learningEnabled
        self.consentGeneration = consentGeneration
    }
}

public struct HostStatusPayload: Sendable, Codable, Equatable {
    public enum Status: String, Sendable, Codable, Equatable {
        case macNotRunning = "mac_not_running"
    }

    public var status: Status

    enum CodingKeys: String, CodingKey, CaseIterable {
        case status
    }

    public init(status: Status = .macNotRunning) {
        self.status = status
    }

    public init(from decoder: Decoder) throws {
        try rejectUnknownKeys(in: decoder, allowed: Set(CodingKeys.allCases.map(\.rawValue)), context: "HostStatusPayload")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.status = try c.decode(Status.self, forKey: .status)
    }
}

// MARK: - Tagged Bridge Payload Union

public enum BridgePayload: Sendable, Equatable {
    case hello(HelloPayload)
    case helloAck(HelloAckPayload)
    case contextEvent(ContextEventPayload)
    case candidateOffer(CandidateOfferPayload)
    case candidateClear(CandidateClearPayload)
    case previewDecision(PreviewDecisionPayload)
    case executeAction(ExecuteActionPayload)
    case actionResult(ActionResultPayload)
    case consentUpdate(ConsentUpdatePayload)
    case hostStatus(HostStatusPayload)
    case workflowDraft(WorkflowDraft)
    case workflowDraftAck(WorkflowDraftAck)
    case activitySync(ActivitySyncPayload)
    case activeReflectionOpen(ActiveReflectionOpenPayload)
    case activeReflectionAck(ActiveReflectionAckPayload)
    case workflowSaved(WorkflowSavedPayload)

    public var messageType: BridgeEnvelope.MessageType {
        switch self {
        case .hello: return .hello
        case .helloAck: return .helloAck
        case .contextEvent: return .contextEvent
        case .candidateOffer: return .candidateOffer
        case .candidateClear: return .candidateClear
        case .previewDecision: return .previewDecision
        case .executeAction: return .executeAction
        case .actionResult: return .actionResult
        case .consentUpdate: return .consentUpdate
        case .hostStatus: return .hostStatus
        case .workflowDraft: return .workflowDraft
        case .workflowDraftAck: return .workflowDraftAck
        case .activitySync: return .activitySync
        case .activeReflectionOpen: return .activeReflectionOpen
        case .activeReflectionAck: return .activeReflectionAck
        case .workflowSaved: return .workflowSaved
        }
    }

    public func encode(to encoder: Encoder) throws {
        switch self {
        case let .hello(p): try p.encode(to: encoder)
        case let .helloAck(p): try p.encode(to: encoder)
        case let .contextEvent(p): try p.encode(to: encoder)
        case let .candidateOffer(p): try p.encode(to: encoder)
        case let .candidateClear(p): try p.encode(to: encoder)
        case let .previewDecision(p): try p.encode(to: encoder)
        case let .executeAction(p): try p.encode(to: encoder)
        case let .actionResult(p): try p.encode(to: encoder)
        case let .consentUpdate(p): try p.encode(to: encoder)
        case let .hostStatus(p): try p.encode(to: encoder)
        case let .workflowDraft(p): try p.encode(to: encoder)
        case let .workflowDraftAck(p): try p.encode(to: encoder)
        case let .activitySync(p): try p.encode(to: encoder)
        case let .activeReflectionOpen(p): try p.encode(to: encoder)
        case let .activeReflectionAck(p): try p.encode(to: encoder)
        case let .workflowSaved(p): try p.encode(to: encoder)
        }
    }

    public func asJSONDictionary() -> [String: JSONValue] {
        guard let data = try? JSONEncoder().encode(EncodableBox(payload: self)),
              let dict = try? JSONDecoder().decode([String: JSONValue].self, from: data) else {
            return [:]
        }
        return dict
    }

    static func decode(
        type: BridgeEnvelope.MessageType,
        from container: KeyedDecodingContainer<BridgeEnvelope.CodingKeys>,
        forKey key: BridgeEnvelope.CodingKeys
    ) throws -> BridgePayload {
        switch type {
        case .hello:
            return .hello(try container.decode(HelloPayload.self, forKey: key))
        case .helloAck:
            return .helloAck(try container.decode(HelloAckPayload.self, forKey: key))
        case .contextEvent:
            return .contextEvent(try container.decode(ContextEventPayload.self, forKey: key))
        case .candidateOffer:
            return .candidateOffer(try container.decode(CandidateOfferPayload.self, forKey: key))
        case .candidateClear:
            return .candidateClear(try container.decode(CandidateClearPayload.self, forKey: key))
        case .previewDecision:
            return .previewDecision(try container.decode(PreviewDecisionPayload.self, forKey: key))
        case .executeAction:
            return .executeAction(try container.decode(ExecuteActionPayload.self, forKey: key))
        case .actionResult:
            return .actionResult(try container.decode(ActionResultPayload.self, forKey: key))
        case .consentUpdate:
            return .consentUpdate(try container.decode(ConsentUpdatePayload.self, forKey: key))
        case .hostStatus:
            return .hostStatus(try container.decode(HostStatusPayload.self, forKey: key))
        case .workflowDraft:
            return .workflowDraft(try container.decode(WorkflowDraft.self, forKey: key))
        case .workflowDraftAck:
            return .workflowDraftAck(try container.decode(WorkflowDraftAck.self, forKey: key))
        case .activitySync:
            return .activitySync(try container.decode(ActivitySyncPayload.self, forKey: key))
        case .activeReflectionOpen:
            return .activeReflectionOpen(try container.decode(ActiveReflectionOpenPayload.self, forKey: key))
        case .activeReflectionAck:
            return .activeReflectionAck(try container.decode(ActiveReflectionAckPayload.self, forKey: key))
        case .workflowSaved:
            return .workflowSaved(try container.decode(WorkflowSavedPayload.self, forKey: key))
        }
    }

    public static func decode(type: BridgeEnvelope.MessageType, from dict: [String: JSONValue]) throws -> BridgePayload {
        let data = try JSONEncoder().encode(dict)
        let decoder = JSONDecoder()
        switch type {
        case .hello: return .hello(try decoder.decode(HelloPayload.self, from: data))
        case .helloAck: return .helloAck(try decoder.decode(HelloAckPayload.self, from: data))
        case .contextEvent: return .contextEvent(try decoder.decode(ContextEventPayload.self, from: data))
        case .candidateOffer: return .candidateOffer(try decoder.decode(CandidateOfferPayload.self, from: data))
        case .candidateClear: return .candidateClear(try decoder.decode(CandidateClearPayload.self, from: data))
        case .previewDecision: return .previewDecision(try decoder.decode(PreviewDecisionPayload.self, from: data))
        case .executeAction: return .executeAction(try decoder.decode(ExecuteActionPayload.self, from: data))
        case .actionResult: return .actionResult(try decoder.decode(ActionResultPayload.self, from: data))
        case .consentUpdate: return .consentUpdate(try decoder.decode(ConsentUpdatePayload.self, from: data))
        case .hostStatus: return .hostStatus(try decoder.decode(HostStatusPayload.self, from: data))
        case .workflowDraft: return .workflowDraft(try decoder.decode(WorkflowDraft.self, from: data))
        case .workflowDraftAck: return .workflowDraftAck(try decoder.decode(WorkflowDraftAck.self, from: data))
        case .activitySync: return .activitySync(try decoder.decode(ActivitySyncPayload.self, from: data))
        case .activeReflectionOpen: return .activeReflectionOpen(try decoder.decode(ActiveReflectionOpenPayload.self, from: data))
        case .activeReflectionAck: return .activeReflectionAck(try decoder.decode(ActiveReflectionAckPayload.self, from: data))
        case .workflowSaved: return .workflowSaved(try decoder.decode(WorkflowSavedPayload.self, from: data))
        }
    }
}

private struct EncodableBox: Encodable {
    let payload: BridgePayload
    func encode(to encoder: Encoder) throws {
        try payload.encode(to: encoder)
    }
}
