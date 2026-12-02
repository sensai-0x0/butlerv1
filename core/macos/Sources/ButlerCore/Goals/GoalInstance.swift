import Foundation

/// Where a value came from (spec §3 step 2, §8). Shown next to every value in the UI.
public enum Provenance: String, Codable, CaseIterable, Sendable {
    /// The user typed or chose it.
    case userProvided
    /// Taken from a file the user picked.
    case userUpload
    /// The user asked Butler to assume it; must be confirmed before dependent work is approved.
    case assumed
    /// Drafted or estimated by a model; unconfirmed.
    case modelEstimate
    /// Butler's recommendation; unconfirmed.
    case recommendation
    /// The user chose to answer later. Carries no text.
    case deferred

    /// Values a person has stood behind. Everything else is a draft or a gap.
    public var isConfirmed: Bool { self == .userProvided || self == .userUpload }
}

/// One answer or assumption, with provenance.
public struct GoalValue: Codable, Equatable, Sendable {
    public var text: String?
    public var provenance: Provenance
    public var updatedAtMs: Int64

    public init(text: String?, provenance: Provenance, updatedAtMs: Int64) {
        self.text = provenance == .deferred ? nil : text
        self.provenance = provenance
        self.updatedAtMs = updatedAtMs
    }

    /// Satisfies a required question: confirmed, or explicitly assumed. Deferred never does.
    public var satisfiesRequirement: Bool {
        guard let text, !text.isEmpty else { return false }
        return provenance != .deferred
    }
}

public enum GoalPhase: String, Codable, Sendable {
    /// Answering discovery questions.
    case discovery
    /// A plan is proposed and waits for the user's approval.
    case planProposed
    /// The approved plan is being worked.
    case active
    /// Every planned stage is approved.
    case completed
}

/// What is stored for a stage. `blocked` and `ready` are never stored: they are computed from the
/// plan graph by `GoalProgress` (guided-goals G3.3.2).
public enum StoredStageState: String, Codable, CaseIterable, Sendable {
    case notStarted
    case inProgress
    case awaitingReview
    case approved
    case stale
    case skipped
}

public struct StageProgress: Codable, Equatable, Sendable {
    public var state: StoredStageState
    /// Times the stage was reopened after approval or staleness.
    public var revisions: Int
    /// The user acknowledged that a qualified professional should review this stage (D5).
    public var professionalReviewAcknowledged: Bool
    /// Goal generation when the stage last started; results from older generations cannot advance it.
    public var startedAtGeneration: Int?

    public init(
        state: StoredStageState, revisions: Int = 0,
        professionalReviewAcknowledged: Bool = false, startedAtGeneration: Int? = nil
    ) {
        self.state = state
        self.revisions = revisions
        self.professionalReviewAcknowledged = professionalReviewAcknowledged
        self.startedAtGeneration = startedAtGeneration
    }
}

/// The personalised plan: which blueprint stages are in, and why the rest are out.
public struct GoalPlan: Codable, Equatable, Sendable {
    public enum Exclusion: String, Codable, Sendable {
        /// The stage's `when` condition does not match the answers.
        case conditionNotMet
        /// The user removed it from the proposed plan.
        case removedByUser
    }

    /// Included stage ids, in blueprint order.
    public var included: [String]
    /// Excluded stage ids and the reason, in blueprint order.
    public var excluded: [String: Exclusion]

    public init(included: [String], excluded: [String: Exclusion]) {
        self.included = included
        self.excluded = excluded
    }
}

/// One user's run of a blueprint (spec §4.1). Values only: every change goes through
/// `GoalStateMachine.apply`, which returns a new instance.
public struct GoalInstance: Codable, Equatable, Sendable, Identifiable {
    public static let schemaVersion = 1

    public var schemaVersion: Int
    public var id: String
    public var blueprintID: String
    public var blueprintVersion: String
    public var title: String
    public var createdAtMs: Int64
    public var updatedAtMs: Int64
    public var phase: GoalPhase
    /// Bumped whenever an input changes (an answer, or a reopened stage). Work started under an
    /// older generation may finish but cannot advance state.
    public var generation: Int
    public var answers: [String: GoalValue]
    public var plan: GoalPlan?
    public var stages: [String: StageProgress]

    public init(id: String, blueprint: GoalBlueprint, title: String, nowMs: Int64) {
        self.schemaVersion = Self.schemaVersion
        self.id = id
        self.blueprintID = blueprint.id
        self.blueprintVersion = blueprint.version
        self.title = title
        self.createdAtMs = nowMs
        self.updatedAtMs = nowMs
        self.phase = .discovery
        self.generation = 0
        self.answers = [:]
        self.plan = nil
        self.stages = [:]
    }

    public func progress(of stageID: String) -> StageProgress? { stages[stageID] }
}
