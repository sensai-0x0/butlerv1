import Foundation

/// Storage port for goals (guided-goals G2.4, ADR-0010). The Mac host implements it on the
/// EncryptedStore; tests and previews use `InMemoryGoalRepository`.
public protocol GoalRepository: Sendable {
    /// Every readable goal, most recently updated first. Unreadable rows are skipped, never half-loaded.
    func listGoals() async throws -> [GoalInstance]
    func loadGoal(id: String) async throws -> GoalInstance?
    func saveGoal(_ goal: GoalInstance) async throws
    func deleteGoal(id: String) async throws
    func deleteAllGoals() async throws
}

/// Encodes and decodes stored goals. Decoding is fail-closed: anything that does not match
/// `shared/schemas/GoalInstance.schema.json` returns nil.
public enum GoalInstanceCodec {
    public static func encode(_ goal: GoalInstance) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(goal)
    }

    public static func decode(_ data: Data) -> GoalInstance? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              hasOnlyKnownKeys(json),
              let goal = try? JSONDecoder().decode(GoalInstance.self, from: data),
              isWellFormed(goal)
        else { return nil }
        return goal
    }

    /// The goal if its values are within the schema's limits; nil otherwise. For stores that decode
    /// typed values themselves (key closure is already guaranteed by the type).
    public static func validated(_ goal: GoalInstance) -> GoalInstance? {
        isWellFormed(goal) ? goal : nil
    }

    private static let rootKeys: Set = ["schemaVersion", "id", "blueprintID", "blueprintVersion", "title",
                                        "createdAtMs", "updatedAtMs", "phase", "generation", "answers", "plan", "stages"]
    private static let valueKeys: Set = ["text", "provenance", "updatedAtMs"]
    private static let planKeys: Set = ["included", "excluded"]
    private static let progressKeys: Set = ["state", "revisions", "professionalReviewAcknowledged", "startedAtGeneration"]

    private static func hasOnlyKnownKeys(_ json: [String: Any]) -> Bool {
        func closed(_ value: Any?, _ allowed: Set<String>) -> Bool {
            guard let obj = value as? [String: Any] else { return value == nil }
            return Set(obj.keys).isSubset(of: allowed)
        }
        let answers = (json["answers"] as? [String: Any])?.values.map { closed($0, valueKeys) } ?? []
        let stages = (json["stages"] as? [String: Any])?.values.map { closed($0, progressKeys) } ?? []
        return Set(json.keys).isSubset(of: rootKeys) && closed(json["plan"], planKeys)
            && !answers.contains(false) && !stages.contains(false)
    }

    private static func isWellFormed(_ goal: GoalInstance) -> Bool {
        guard goal.schemaVersion == GoalInstance.schemaVersion,
              BlueprintText.fits(goal.id, max: 64), BlueprintText.isSlug(goal.blueprintID),
              BlueprintText.isSemver(goal.blueprintVersion),
              BlueprintText.fits(goal.title, max: GoalStateMachine.maxTitleLength),
              goal.createdAtMs >= 0, goal.updatedAtMs >= 0, goal.generation >= 0
        else { return false }
        let answersOK = goal.answers.allSatisfy { key, value in
            BlueprintText.isIdentifier(key) && value.updatedAtMs >= 0
                && (value.text.map { BlueprintText.fits($0, max: GoalDiscovery.maxLongTextLength) } ?? true)
        }
        let stagesOK = goal.stages.allSatisfy { key, progress in
            BlueprintText.isIdentifier(key) && (0...20).contains(progress.revisions)
                && (progress.startedAtGeneration ?? 0) >= 0
        }
        let planOK = goal.plan.map { plan in
            Set(plan.included).count == plan.included.count && plan.included.count <= 20
                && plan.included.allSatisfy(BlueprintText.isIdentifier)
                && plan.excluded.keys.allSatisfy(BlueprintText.isIdentifier)
        } ?? true
        return answersOK && stagesOK && planOK
    }
}

/// A repository held in memory. For tests and SwiftUI previews only; nothing persists.
public actor InMemoryGoalRepository: GoalRepository {
    private var goals: [String: GoalInstance] = [:]

    public init(goals: [GoalInstance] = []) {
        self.goals = Dictionary(goals.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
    }

    public func listGoals() async throws -> [GoalInstance] {
        goals.values.sorted { ($0.updatedAtMs, $0.id) > ($1.updatedAtMs, $1.id) }
    }

    public func loadGoal(id: String) async throws -> GoalInstance? { goals[id] }
    public func saveGoal(_ goal: GoalInstance) async throws { goals[goal.id] = goal }
    public func deleteGoal(id: String) async throws { goals[id] = nil }
    public func deleteAllGoals() async throws { goals = [:] }
}
