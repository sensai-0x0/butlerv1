import ButlerCore
import Foundation
import Testing

private let instanceFixtures = GoalFixtures.repoRoot.appendingPathComponent("shared/schemas/fixtures/goal-instance")

private func instanceFiles(_ kind: String) -> [URL] {
    ((try? FileManager.default.contentsOfDirectory(
        at: instanceFixtures.appendingPathComponent(kind), includingPropertiesForKeys: nil
    )) ?? []).filter { $0.pathExtension == "json" }
}

@Suite("Goal instance contract")
struct GoalInstanceContractTests {
    @Test("valid fixtures decode and re-encode to identical JSON")
    func validRoundTrip() throws {
        let files = instanceFiles("valid")
        #expect(files.count >= 2)
        for url in files {
            let data = try Data(contentsOf: url)
            let goal = try #require(GoalInstanceCodec.decode(data), "rejected \(url.lastPathComponent)")
            let lhs = try JSONSerialization.jsonObject(with: data) as? NSDictionary
            let rhs = try JSONSerialization.jsonObject(with: GoalInstanceCodec.encode(goal)) as? NSDictionary
            #expect(lhs == rhs, "round trip changed \(url.lastPathComponent)")
        }
    }

    @Test("invalid fixtures are refused, never partially loaded")
    func invalidRejected() throws {
        let files = instanceFiles("invalid")
        #expect(files.count >= 8)
        for url in files {
            #expect(GoalInstanceCodec.decode(try Data(contentsOf: url)) == nil, "accepted \(url.lastPathComponent)")
        }
    }

    @Test("a goal driven by the state machine always encodes to a valid instance")
    func machineOutputIsValid() throws {
        var d = try GoalDriver()
        d.answerFull()
        d.must(.proposePlan)
        d.must(.approvePlan)
        d.finish("discovery")
        let data = try GoalInstanceCodec.encode(d.goal)
        #expect(GoalInstanceCodec.decode(data) == d.goal)
    }
}

@Suite("In-memory goal repository")
struct InMemoryGoalRepositoryTests {
    @Test("saves, lists newest first, loads, and deletes")
    func crud() async throws {
        let repo = InMemoryGoalRepository()
        let bp = try GoalFixtures.blueprint()
        var first = GoalInstance(id: "a", blueprint: bp, title: "First", nowMs: 1)
        let second = GoalInstance(id: "b", blueprint: bp, title: "Second", nowMs: 2)
        try await repo.saveGoal(first)
        try await repo.saveGoal(second)
        #expect(try await repo.listGoals().map(\.id) == ["b", "a"])
        first.updatedAtMs = 3
        try await repo.saveGoal(first)
        #expect(try await repo.listGoals().map(\.id) == ["a", "b"])
        #expect(try await repo.loadGoal(id: "b")?.title == "Second")
        try await repo.deleteGoal(id: "b")
        #expect(try await repo.loadGoal(id: "b") == nil)
        try await repo.deleteAllGoals()
        #expect(try await repo.listGoals().isEmpty)
    }
}
