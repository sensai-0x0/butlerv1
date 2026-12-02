import ButlerCore
import Foundation
import Testing

/// SplitMix64: a tiny seeded generator so property runs are reproducible.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Random but valid blueprints: stage i may depend on any earlier stage, read the shared answers,
/// and read documents from its ancestors; some stages are conditional on a choice answer.
enum RandomBlueprint {
    static func make(_ rng: inout SeededRandom) throws -> GoalBlueprint {
        let count = Int.random(in: 2...8, using: &rng)
        var stages: [[String: Any]] = []
        var ancestors: [[Int]] = []
        for i in 0..<count {
            let deps = (0..<i).filter { _ in Bool.random(using: &rng) }
            let reach = Set(deps + deps.flatMap { ancestors[$0] }).sorted()
            ancestors.append(reach)
            var inputs = ["answer:topic"]
            if let doc = reach.randomElement(using: &rng) { inputs.append("document:doc_\(doc)") }
            var stage: [String: Any] = [
                "id": "s\(i)", "name": "Stage \(i)", "summary": "Stage \(i)",
                "dependsOn": deps.map { "s\($0)" },
                "tasks": [["id": "t\(i)", "name": "Task \(i)", "capability": "userInput", "required": true,
                           "inputs": inputs]],
                "outputs": ["doc_\(i)"]
            ]
            if i > 0, Int.random(in: 0..<4, using: &rng) == 0 { stage["when"] = ["answer": "mode", "in": ["a"]] }
            if Bool.random(using: &rng) { stage["professionalReview"] = ["finance"] }
            stages.append(stage)
        }
        let json: [String: Any] = [
            "id": "random", "version": "1.0.0", "name": "Random", "category": "project", "summary": "Random",
            "outcomes": ["Done"],
            "discovery": [
                ["id": "topic", "prompt": "Topic?", "kind": "text", "required": true],
                ["id": "mode", "prompt": "Mode?", "kind": "choice", "choices": ["a", "b"], "required": true]
            ],
            "documents": (0..<count).map { ["id": "doc_\($0)", "name": "Doc \($0)", "kind": "markdown",
                                            "sections": [["id": "body", "title": "Body"]]] },
            "stages": stages,
            "governance": ["maxRevisionsPerStage": 3]
        ]
        return try GoalBlueprintLoader.load(try JSONSerialization.data(withJSONObject: json)).get()
    }

    static func event(_ goal: GoalInstance, _ bp: GoalBlueprint, _ rng: inout SeededRandom) -> GoalEvent {
        // Mostly act on stages that can move, so runs reach approvals; sometimes pick any stage.
        let movable = bp.stages.map(\.id).filter {
            let state = GoalProgress.displayState(of: $0, in: goal, blueprint: bp)
            return state != .blocked && state != .skipped && state != .approved
        }
        let pool = movable.isEmpty || Int.random(in: 0..<4, using: &rng) == 0 ? bp.stages.map(\.id) : movable
        let stage = pool.randomElement(using: &rng)!
        switch Int.random(in: 0..<12, using: &rng) {
        case 0: return .answer(questionID: "topic", text: Int.random(in: 0..<10, using: &rng) == 0 ? "y" : "x",
                               provenance: Int.random(in: 0..<4, using: &rng) == 0 ? .assumed : .userProvided)
        case 1: return .answer(questionID: "mode", text: Int.random(in: 0..<10, using: &rng) == 0 ? "b" : "a",
                               provenance: .userProvided)
        case 2: return .proposePlan
        case 3: return .approvePlan
        case 4, 5: return .startStage(stage)
        case 6, 7: return .submitForReview(stage, generation: goal.stages[stage]?.startedAtGeneration ?? 0)
        case 8: return .requestChanges(stage)
        case 9, 10: return .approveStage(stage, acknowledgedProfessionalReview: true)
        default: return .reopenStage(stage)
        }
    }
}

@Suite("Goal state machine properties")
struct GoalPropertyTests {
    private func run(seed: UInt64, steps: Int) throws -> (GoalInstance, [GoalEvent]) {
        var rng = SeededRandom(seed: seed)
        let bp = try RandomBlueprint.make(&rng)
        var goal = GoalInstance(id: "g", blueprint: bp, title: "Random", nowMs: 0)
        var log: [GoalEvent] = []
        for step in 0..<steps {
            let event = RandomBlueprint.event(goal, bp, &rng)
            guard case let .success(next) = GoalStateMachine.apply(event, to: goal, blueprint: bp, nowMs: Int64(step))
            else { continue }
            try checkInvariants(before: goal, after: next, event: event, blueprint: bp, seed: seed)
            goal = next
            log.append(event)
        }
        return (goal, log)
    }

    private func checkInvariants(
        before: GoalInstance, after: GoalInstance, event: GoalEvent, blueprint bp: GoalBlueprint, seed: UInt64
    ) throws {
        let context = "seed \(seed), event \(event)"
        #expect(after.generation >= before.generation, "generation went backwards: \(context)")
        if after.phase == .active || after.phase == .completed {
            #expect((after.phase == .completed) == GoalProgress.isComplete(after), "phase disagrees: \(context)")
        }
        for id in after.plan?.included ?? [] {
            let state = GoalProgress.displayState(of: id, in: after, blueprint: bp)
            if after.phase == .active || after.phase == .completed,
               [.ready, .inProgress, .awaitingReview, .approved].contains(state) {
                #expect(GoalProgress.waitingOn(id, in: after, blueprint: bp).isEmpty,
                        "\(id) is \(String(describing: state)) with unapproved dependencies: \(context)")
            }
            let newlyApproved = after.stages[id]?.state == .approved && before.stages[id]?.state != .approved
            if newlyApproved {
                #expect(event == .approveStage(id, acknowledgedProfessionalReview: true),
                        "\(id) became approved without the user approving it: \(context)")
                #expect(GoalProgress.assumedInputs(of: id, in: after, blueprint: bp).isEmpty,
                        "\(id) approved on an unconfirmed assumption: \(context)")
            }
        }
    }

    @Test("invariants hold over random blueprints and event streams", arguments: 0..<60)
    func invariants(seed: Int) throws {
        _ = try run(seed: UInt64(seed), steps: 400)
    }

    @Test("replaying the same events yields the same goal")
    func replay() throws {
        let (goal, log) = try run(seed: 7, steps: 300)
        var rng = SeededRandom(seed: 7)
        let bp = try RandomBlueprint.make(&rng)
        var replayed = GoalInstance(id: "g", blueprint: bp, title: "Random", nowMs: 0)
        var now: Int64 = 0
        for event in log {
            now += 1
            replayed = try GoalStateMachine.apply(event, to: replayed, blueprint: bp, nowMs: now).get()
        }
        #expect(replayed.stages == goal.stages)
        #expect(replayed.plan == goal.plan)
        #expect(replayed.generation == goal.generation)
        #expect(replayed.phase == goal.phase)
    }

    @Test("random runs actually reach approval and completion")
    func coverage() throws {
        var completed = 0
        for seed in 0..<60 {
            if try run(seed: UInt64(seed), steps: 400).0.stages.values.contains(where: { $0.state == .approved }) {
                completed += 1
            }
        }
        #expect(completed > 10, "the generator should exercise approvals")
    }
}
