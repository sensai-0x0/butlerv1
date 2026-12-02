import Foundation

/// What Butler remembers about a finished goal (spec §7, guided-goals G7.1). Recorded only with the
/// user's local-learning consent; deleted with its goal or when consent is withdrawn (ADR-0010).
public struct GoalEpisode: Codable, Equatable, Sendable, Identifiable {
    public var goalID: String
    public var blueprintID: String
    public var blueprintVersion: String
    public var title: String
    public var completedAtMs: Int64
    /// Answers the user confirmed, for reuse in a later goal. Assumptions are not remembered.
    public var confirmedAnswers: [String: String]
    /// Questions answered later or assumed rather than answered up front.
    public var deferredOrAssumed: [String]
    /// Revision count per stage.
    public var revisions: [String: Int]
    public var includedStages: [String]

    public var id: String { goalID }

    public init(
        goalID: String, blueprintID: String, blueprintVersion: String, title: String, completedAtMs: Int64,
        confirmedAnswers: [String: String], deferredOrAssumed: [String], revisions: [String: Int],
        includedStages: [String]
    ) {
        self.goalID = goalID
        self.blueprintID = blueprintID
        self.blueprintVersion = blueprintVersion
        self.title = title
        self.completedAtMs = completedAtMs
        self.confirmedAnswers = confirmedAnswers
        self.deferredOrAssumed = deferredOrAssumed
        self.revisions = revisions
        self.includedStages = includedStages
    }

    public static func from(_ goal: GoalInstance, nowMs: Int64) -> GoalEpisode? {
        guard goal.phase == .completed, let plan = goal.plan else { return nil }
        let confirmed = goal.answers.compactMapValues { value in
            value.provenance.isConfirmed ? value.text : nil
        }
        let gaps = goal.answers.filter { $0.value.provenance == .assumed || $0.value.provenance == .deferred }
            .keys.sorted()
        return GoalEpisode(
            goalID: goal.id, blueprintID: goal.blueprintID, blueprintVersion: goal.blueprintVersion,
            title: goal.title, completedAtMs: nowMs, confirmedAnswers: confirmed, deferredOrAssumed: gaps,
            revisions: plan.included.reduce(into: [:]) { $0[$1] = goal.stages[$1]?.revisions ?? 0 },
            includedStages: plan.included
        )
    }
}

/// A proposed improvement to a blueprint, derived from episodes at read time (G7.4). Never applied
/// automatically: a person decides whether to publish a new blueprint version.
public struct GoalLearning: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// A stage is often reopened: its inputs may need more discovery first.
        case stageOftenReopened(String)
        /// A question is usually deferred or assumed: it may be asked too early or be unclear.
        case questionOftenUnanswered(String)
    }

    public let blueprintID: String
    public let kind: Kind
    /// Episodes where it happened, out of `evidence` episodes.
    public let occurrences: Int
    public let evidence: Int

    public init(blueprintID: String, kind: Kind, occurrences: Int, evidence: Int) {
        self.blueprintID = blueprintID
        self.kind = kind
        self.occurrences = occurrences
        self.evidence = evidence
    }
}

public enum GoalLearnings {
    public static let minimumEpisodes = 3
    public static let minimumShare = 0.5

    public static func propose(from episodes: [GoalEpisode], blueprint: GoalBlueprint) -> [GoalLearning] {
        let relevant = episodes.filter { $0.blueprintID == blueprint.id }
        guard relevant.count >= minimumEpisodes else { return [] }
        func qualifies(_ count: Int) -> Bool { Double(count) / Double(relevant.count) >= minimumShare }
        let stages = blueprint.stages.map(\.id).compactMap { id -> GoalLearning? in
            let count = relevant.filter { ($0.revisions[id] ?? 0) > 0 }.count
            return qualifies(count) ? GoalLearning(blueprintID: blueprint.id, kind: .stageOftenReopened(id),
                                                   occurrences: count, evidence: relevant.count) : nil
        }
        let questions = blueprint.discovery.map(\.id).compactMap { id -> GoalLearning? in
            let count = relevant.filter { $0.deferredOrAssumed.contains(id) }.count
            return qualifies(count) ? GoalLearning(blueprintID: blueprint.id, kind: .questionOftenUnanswered(id),
                                                   occurrences: count, evidence: relevant.count) : nil
        }
        return stages + questions
    }

    /// Answers a new goal can reuse from a finished one the user chose (G7.3). Only questions the new
    /// blueprint asks, and only as assumptions: the user confirms each one before work depends on it.
    public static func prefill(from episode: GoalEpisode, for blueprint: GoalBlueprint) -> [(String, String)] {
        blueprint.discovery.compactMap { question in
            episode.confirmedAnswers[question.id].map { (question.id, $0) }
        }
    }
}
