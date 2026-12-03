import ButlerCore
import ButlerIntelligenceHost
import Foundation

/// Guided goals (P6.2): model-proposed blueprints wait here for the person's decision. Approval
/// compiles the blueprint through WorkflowPlanner and stores it; only the person marks steps done.
@MainActor
public final class SuggestedGoalCenter: ObservableObject, SuggestedGoalProposalSink {
    public struct Proposal: Identifiable, Equatable, Sendable {
        public let id: String
        public let blueprint: SuggestedGoalBlueprint
        public let origin: String
    }

    @Published public private(set) var proposals: [Proposal] = []
    @Published public private(set) var goals: [SuggestedGoalRecord] = []
    @Published public private(set) var planning = false

    private let store: EncryptedStore?
    private let registry: ToolRegistry
    public var supervisor: SupervisorFeed?
    private var seen = Set<String>()
    public var planner: SuggestedGoalPlanner?

    public init(store: EncryptedStore?, registry: ToolRegistry = ToolRegistry()) {
        self.store = store
        self.registry = registry
    }

    public func load() async {
        goals = (try? await store?.listSuggestedGoals()) ?? []
    }

    // MARK: SuggestedGoalProposalSink (model proposals via host.tool.propose → goals.create)

    public func propose(_ blueprint: SuggestedGoalBlueprint, proposalID: String) async -> SuggestedGoalProposalOutcome {
        guard seen.insert(proposalID).inserted else { return .duplicate }  // idempotent on the tool-call id
        proposals.append(Proposal(id: proposalID, blueprint: blueprint, origin: "model"))
        await audit("goal.proposed", "Model proposed a guided goal (\(blueprint.steps.count) steps)")
        return .queued(proposalID: proposalID)
    }

    /// Person-initiated planning: asks the runtime for a blueprint, which still needs approval.
    public func plan(_ text: String) async -> Bool {
        guard let planner, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        planning = true
        defer { planning = false }
        guard let blueprint = try? await planner.propose(goal: text) else { return false }
        let id = UUID().uuidString
        seen.insert(id)
        proposals.append(Proposal(id: id, blueprint: blueprint, origin: "person"))
        return true
    }

    public func approve(_ proposalID: String) async {
        guard let index = proposals.firstIndex(where: { $0.id == proposalID }) else { return }
        let proposal = proposals.remove(at: index)
        guard let goal = try? SuggestedGoalRecord.approved(proposal.blueprint, id: UUID().uuidString, origin: proposal.origin,
                                                  registry: registry, nowMs: Self.nowMs()) else { return }
        try? await store?.saveSuggestedGoal(goal)
        goals.insert(goal, at: 0)
        await supervisor?.record { [try $0.goalDecided("approved", stepCount: goal.steps.count, goalID: goal.id)] }
        await audit("goal.approved", "Person approved a guided goal (\(goal.steps.count) steps)")
    }

    public func decline(_ proposalID: String) async {
        if let proposal = proposals.first(where: { $0.id == proposalID }) {
            await supervisor?.record { [try $0.goalDecided("declined", stepCount: proposal.blueprint.steps.count,
                                                           goalID: proposalID)] }
        }
        proposals.removeAll { $0.id == proposalID }
        await audit("goal.declined", "Person declined a proposed guided goal")
    }

    /// The only way a step's status changes.
    public func setStep(goalID: String, stepID: String, done: Bool) async {
        guard let index = goals.firstIndex(where: { $0.id == goalID }),
              let updated = goals[index].settingStep(stepID, done: done, nowMs: Self.nowMs()) else { return }
        goals[index] = updated
        try? await store?.saveSuggestedGoal(updated)
    }

    public func delete(goalID: String) async {
        goals.removeAll { $0.id == goalID }
        try? await store?.deleteSuggestedGoal(id: goalID)
    }

    private func audit(_ type: String, _ summary: String) async {
        try? await store?.appendAuditEvent(AuditEvent(eventID: UUID().uuidString,
                                                      timestamp: ISO8601DateFormatter().string(from: Date()),
                                                      eventType: type, actor: "user", summary: summary))
    }

    static func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
}
