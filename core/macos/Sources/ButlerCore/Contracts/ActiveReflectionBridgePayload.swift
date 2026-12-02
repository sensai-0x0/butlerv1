import Foundation

public struct ActiveReflectionOpenPayload: Sendable, Codable, Equatable {
    public var draftId: String?

    enum CodingKeys: String, CodingKey, CaseIterable { case draftId }

    public init(draftId: String? = nil) { self.draftId = draftId }

    public init(from decoder: Decoder) throws {
        try StrictKeys.check(decoder, allowed: CodingKeys.allCases.map(\.rawValue))
        let container = try decoder.container(keyedBy: CodingKeys.self)
        draftId = try container.decodeIfPresent(String.self, forKey: .draftId)
        if let draftId {
            try WorkflowDraftError.require(!draftId.isEmpty && draftId.count <= 64, "draftId")
        }
    }
}

public struct ActiveReflectionAckPayload: Sendable, Codable, Equatable {
    public enum Status: String, Sendable, Codable, Equatable { case opened, unavailable }

    public var status: Status
    public var draftId: String?

    enum CodingKeys: String, CodingKey, CaseIterable { case status, draftId }

    public init(status: Status, draftId: String? = nil) {
        self.status = status
        self.draftId = draftId
    }

    public init(from decoder: Decoder) throws {
        try StrictKeys.check(decoder, allowed: CodingKeys.allCases.map(\.rawValue))
        let container = try decoder.container(keyedBy: CodingKeys.self)
        status = try container.decode(Status.self, forKey: .status)
        draftId = try container.decodeIfPresent(String.self, forKey: .draftId)
        if let draftId {
            try WorkflowDraftError.require(!draftId.isEmpty && draftId.count <= 64, "draftId")
        }
    }
}

public struct WorkflowSavedPayload: Sendable, Codable, Equatable {
    public var workflowId: String
    public var name: String
    public var version: Int

    enum CodingKeys: String, CodingKey, CaseIterable { case workflowId, name, version }

    public init(workflowId: String, name: String, version: Int) {
        self.workflowId = workflowId
        self.name = name
        self.version = version
    }

    public init(from decoder: Decoder) throws {
        try StrictKeys.check(decoder, allowed: CodingKeys.allCases.map(\.rawValue))
        let container = try decoder.container(keyedBy: CodingKeys.self)
        workflowId = try container.decode(String.self, forKey: .workflowId)
        name = try container.decode(String.self, forKey: .name)
        version = try container.decode(Int.self, forKey: .version)
        try WorkflowDraftError.require(!workflowId.isEmpty && workflowId.count <= 64, "workflowId")
        try WorkflowDraftError.require(!name.isEmpty && name.count <= 60, "name")
        try WorkflowDraftError.require(version >= 1, "version")
    }
}
