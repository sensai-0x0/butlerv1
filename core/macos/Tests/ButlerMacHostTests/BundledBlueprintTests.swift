import ButlerCore
@testable import ButlerMacHostKit
import Foundation
import Testing

@Suite("Bundled goal blueprints (guided-goals G8.1)")
struct BundledBlueprintTests {
    @Test("every bundled blueprint loads with no rejections")
    func allLoad() {
        let registry = BlueprintRegistry(source: BundleBlueprintSource())
        #expect(!registry.sourceFailed)
        #expect(registry.rejected.isEmpty)
        #expect(Set(registry.list().map(\.id)) == ["establish-business", "project-launch", "learning-programme"])
    }

    @Test("the three blueprints exercise different shapes")
    func shapes() throws {
        let registry = BlueprintRegistry(source: BundleBlueprintSource())
        let business = try #require(registry.latest(id: "establish-business"))
        let project = try #require(registry.latest(id: "project-launch"))
        let learning = try #require(registry.latest(id: "learning-programme"))
        #expect(business.stages.contains { $0.needsProfessionalReview })
        #expect(business.links?.allSatisfy { $0.url.hasPrefix("https://") } == true)
        #expect(project.stages.contains { $0.when != nil })
        #expect(learning.stages.contains { $0.when != nil })
        for bp in [business, project, learning] {
            let graph = try StageGraph(bp.stages)
            #expect(graph.topologicalOrder.count == bp.stages.count)
        }
    }

    @Test("a missing resource directory yields an empty catalogue, not a crash")
    func missingDirectory() {
        let registry = BlueprintRegistry(source: BundleBlueprintSource(directory: nil))
        #expect(registry.list().isEmpty)
    }
}
