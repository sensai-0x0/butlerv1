@testable import ButlerCore
import Foundation
import Testing

@Suite struct GoalBlueprintTests {
    static let blueprint = GoalBlueprint(title: "Draft the business plan", objective: "Have a plan to share.", steps: [
        .init(id: "review", title: "Review with Sam", kind: .manual, dependsOn: ["outline"]),
        .init(id: "research", title: "Collect notes", kind: .manual),
        .init(id: "outline", title: "Outline the plan", kind: .assisted, dependsOn: ["research"]),
    ])

    @Test func compilesToAnOrderedPlanOverRegisteredTools() throws {
        let steps = try Self.blueprint.compile(registry: ToolRegistry())
        #expect(steps.map(\.stepID) == ["research", "outline", "review"])
        #expect(steps.map(\.tool) == ["goals.manual_step", "llm.draft_document", "goals.manual_step"])
        #expect(steps.allSatisfy { $0.status == .pending })
        #expect(steps.first { $0.stepID == "outline" }?.approvalRequired == true)
    }

    @Test func rejectsCyclesMissingDependenciesAndBadFields() {
        let cycle = GoalBlueprint(title: "t", objective: "o", steps: [
            .init(id: "a", title: "A", kind: .manual, dependsOn: ["b"]), .init(id: "b", title: "B", kind: .manual, dependsOn: ["a"]),
        ])
        #expect(throws: (any Error).self) { try cycle.compile(registry: ToolRegistry()) }
        let missing = GoalBlueprint(title: "t", objective: "o", steps: [.init(id: "a", title: "A", kind: .manual, dependsOn: ["zzz"])])
        #expect(throws: (any Error).self) { try missing.compile(registry: ToolRegistry()) }
        for bad in [GoalBlueprint(title: "", objective: "o", steps: [.init(id: "a", title: "A", kind: .manual)]),
                    GoalBlueprint(title: "t", objective: "o", steps: []),
                    GoalBlueprint(title: "t", objective: "o", steps: [.init(id: "Bad Id", title: "A", kind: .manual)])] {
            #expect(throws: GoalBlueprint.BlueprintError.self) { try bad.validate() }
        }
    }

    @Test func decodesTheSharedFixture() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/schemas/fixtures/goal-blueprint/valid/three_steps.json")
        let decoded = try JSONDecoder().decode(GoalBlueprint.self, from: Data(contentsOf: fixture))
        #expect(try decoded.compile(registry: ToolRegistry()).count == 3)
    }
}
