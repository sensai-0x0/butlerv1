import Foundation

/// One section of a document version, with the provenance of its text (spec §8).
public struct DocumentSection: Codable, Equatable, Sendable, Identifiable {
    public static let maxTextLength = 20_000

    public var id: String
    public var text: String
    public var provenance: Provenance

    public init(id: String, text: String, provenance: Provenance) {
        self.id = id
        self.text = text
        self.provenance = provenance
    }
}

/// An immutable snapshot of a document. Edits always create a new version (G5.2.1).
public struct DocumentVersion: Codable, Equatable, Sendable, Identifiable {
    public var number: Int
    public var parent: Int?
    public var createdAtMs: Int64
    /// Goal generation the inputs were read at.
    public var generation: Int
    /// What produced it: a capability, or `userInput` for a person's edit.
    public var capability: GoalCapability
    public var sections: [DocumentSection]

    public var id: Int { number }

    public init(
        number: Int, parent: Int?, createdAtMs: Int64, generation: Int,
        capability: GoalCapability, sections: [DocumentSection]
    ) {
        self.number = number
        self.parent = parent
        self.createdAtMs = createdAtMs
        self.generation = generation
        self.capability = capability
        self.sections = sections
    }

    public func section(_ id: String) -> DocumentSection? { sections.first { $0.id == id } }
}

/// Derived from the producing stage, so a document can never claim more than its stage.
public enum DocumentStatus: String, Sendable, CaseIterable {
    case notStarted, draft, awaitingReview, approved, mayNeedUpdating, notInPlan
}

/// A goal's document for one blueprint `DocumentSpec`, with its full version history.
public struct GoalDocument: Codable, Equatable, Sendable, Identifiable {
    public var goalID: String
    public var specID: String
    public var versions: [DocumentVersion]
    /// The version current when the producing stage was last approved. Never pruned.
    public var approvedVersion: Int?

    public var id: String { "\(goalID)/\(specID)" }
    public var latest: DocumentVersion? { versions.last }

    public init(goalID: String, specID: String, versions: [DocumentVersion] = [], approvedVersion: Int? = nil) {
        self.goalID = goalID
        self.specID = specID
        self.versions = versions
        self.approvedVersion = approvedVersion
    }

    public func version(_ number: Int) -> DocumentVersion? { versions.first { $0.number == number } }

    /// Status from the producing stage's display state.
    public static func status(
        of specID: String, documents: [String: GoalDocument], goal: GoalInstance, blueprint: GoalBlueprint
    ) -> DocumentStatus {
        guard let stage = blueprint.producer(of: specID),
              let state = GoalProgress.displayState(of: stage.id, in: goal, blueprint: blueprint)
        else { return .notInPlan }
        let hasVersion = documents[specID]?.latest != nil
        switch state {
        case .skipped: return .notInPlan
        case .blocked, .ready: return hasVersion ? .draft : .notStarted
        case .inProgress: return hasVersion ? .draft : .notStarted
        case .awaitingReview: return .awaitingReview
        case .approved: return .approved
        case .stale: return .mayNeedUpdating
        }
    }
}
