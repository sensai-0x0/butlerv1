import ButlerCore
import Foundation
import Testing

/// Shared blueprint fixtures (`shared/schemas/fixtures/goal-blueprint/`), also run by the Python
/// builder's tests, so the Swift loader and `blueprint_rules.py` agree (guided-goals G1.4).
enum GoalFixtures {
    static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // ButlerCoreTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // macos
        .deletingLastPathComponent() // core
        .deletingLastPathComponent() // repo
    static let dir = repoRoot.appendingPathComponent("shared/schemas/fixtures/goal-blueprint")
    static let schema = repoRoot.appendingPathComponent("shared/schemas/GoalBlueprint.schema.json")

    static func files(_ kind: String) -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: dir.appendingPathComponent(kind), includingPropertiesForKeys: nil
        )) ?? []
        return urls.filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func data(_ kind: String, _ name: String) throws -> Data {
        try Data(contentsOf: dir.appendingPathComponent(kind).appendingPathComponent("\(name).json"))
    }

    static func blueprint(_ name: String = "full") throws -> GoalBlueprint {
        try GoalBlueprintLoader.load(try data("valid", name)).get()
    }
}

@Suite("Goal blueprint contract")
struct GoalBlueprintContractTests {
    @Test("fixture sets exist")
    func fixturesExist() {
        #expect(GoalFixtures.files("valid").count >= 2)
        #expect(GoalFixtures.files("invalid").count >= 10)
        #expect(GoalFixtures.files("invalid-semantic").count >= 15)
    }

    @Test("valid fixtures load and re-encode to identical JSON")
    func validRoundTrip() throws {
        for url in GoalFixtures.files("valid") {
            let data = try Data(contentsOf: url)
            let blueprint = try GoalBlueprintLoader.load(data).get()
            let reencoded = try JSONEncoder().encode(blueprint)
            let lhs = try JSONSerialization.jsonObject(with: data) as? NSDictionary
            let rhs = try JSONSerialization.jsonObject(with: reencoded) as? NSDictionary
            #expect(lhs == rhs, "round trip changed \(url.lastPathComponent)")
        }
    }

    @Test("schema-invalid fixtures are rejected before any semantic check")
    func schemaInvalidRejected() throws {
        for url in GoalFixtures.files("invalid") {
            let result = GoalBlueprintLoader.load(try Data(contentsOf: url))
            guard case let .failure(error) = result else {
                Issue.record("accepted \(url.lastPathComponent)")
                continue
            }
            #expect(!error.isSemantic, "\(url.lastPathComponent) should fail structurally: \(error)")
        }
    }

    @Test("semantic fixtures decode but fail the blueprint rules")
    func semanticInvalidRejected() throws {
        for url in GoalFixtures.files("invalid-semantic") {
            let result = GoalBlueprintLoader.load(try Data(contentsOf: url))
            guard case let .failure(error) = result else {
                Issue.record("accepted \(url.lastPathComponent)")
                continue
            }
            #expect(error.isSemantic, "\(url.lastPathComponent) should fail the rules: \(error)")
        }
    }

    @Test("Swift enums match the schema's closed enums")
    func enumsMatchSchema() throws {
        let schema = try #require(
            try JSONSerialization.jsonObject(with: Data(contentsOf: GoalFixtures.schema)) as? [String: Any]
        )
        let defs = try #require(schema["$defs"] as? [String: Any])
        func enumValues(_ def: String, _ property: String) -> Set<String> {
            let props = (defs[def] as? [String: Any])?["properties"] as? [String: Any]
            let prop = props?[property] as? [String: Any]
            let direct = prop?["enum"] as? [String]
            let items = (prop?["items"] as? [String: Any])?["enum"] as? [String]
            return Set(direct ?? items ?? [])
        }
        #expect(enumValues("Task", "capability") == Set(GoalCapability.allCases.map(\.rawValue)))
        #expect(enumValues("Question", "kind") == Set(GoalBlueprint.QuestionKind.allCases.map(\.rawValue)))
        #expect(enumValues("DocumentSpec", "kind") == Set(GoalBlueprint.DocumentKind.allCases.map(\.rawValue)))
        #expect(enumValues("Stage", "professionalReview") == Set(GoalBlueprint.ReviewTopic.allCases.map(\.rawValue)))
        let category = (schema["properties"] as? [String: Any])?["category"] as? [String: Any]
        #expect(Set(category?["enum"] as? [String] ?? []) == Set(GoalBlueprint.Category.allCases.map(\.rawValue)))
    }
}

@Suite("Goal blueprint rules")
struct GoalBlueprintRuleTests {
    @Test("specific rules name the problem")
    func messages() throws {
        func errors(_ name: String) throws -> [String] {
            guard case let .failure(error) = GoalBlueprintLoader.load(try GoalFixtures.data("invalid-semantic", name))
            else { return [] }
            return error.messages
        }
        #expect(try errors("cycle").contains { $0.hasPrefix("stage dependency cycle") })
        #expect(try errors("input_not_upstream").contains { $0.contains("no upstream stage produces") })
        #expect(try errors("document_produced_twice").contains { $0.contains("more than one stage") })
        #expect(try errors("condition_value_not_a_choice").contains { $0.contains("is not a choice") })
    }

    @Test("input references parse both kinds and reject anything else")
    func inputRefs() {
        #expect(GoalBlueprint.InputRef(rawValue: "answer:budget") == .answer("budget"))
        #expect(GoalBlueprint.InputRef(rawValue: "document:plan") == .document("plan"))
        #expect(GoalBlueprint.InputRef(rawValue: "file:/etc/passwd") == nil)
        #expect(GoalBlueprint.InputRef(rawValue: "answer:Bad-Id") == nil)
    }

    @Test("stage graph gives upstream stages and a dependency-respecting order")
    func stageGraph() throws {
        let graph = try StageGraph(try GoalFixtures.blueprint().stages)
        #expect(graph.ancestors(of: "review") == ["discovery", "registration", "financials"])
        #expect(graph.descendants(of: "discovery") == ["registration", "financials", "review"])
        let order = graph.topologicalOrder
        #expect(order.first == "discovery" && order.last == "review")
    }

    @Test("a cyclic graph cannot be built")
    func cyclicGraph() {
        let a = GoalBlueprint.Stage.fixture(id: "a", dependsOn: ["b"])
        let b = GoalBlueprint.Stage.fixture(id: "b", dependsOn: ["a"])
        #expect(throws: StageGraph.GraphError.self) { try StageGraph([a, b]) }
    }
}

extension GoalBlueprint.Stage {
    static func fixture(id: String, dependsOn: [String]) -> Self {
        .init(
            id: id, name: id, summary: id, dependsOn: dependsOn, when: nil,
            tasks: [.init(id: "\(id)_task", name: "Task", capability: .userInput, required: true, inputs: [])],
            outputs: [], professionalReview: nil
        )
    }
}
