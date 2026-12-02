import ButlerCore
@testable import ButlerMacHostKit
import Foundation
import Testing

/// Opt-in eval of real on-device drafts (guided-goals G8.3). Skipped unless BUTLER_LIVE_MODEL=1 and
/// the model is available, so CI stays deterministic. Run:
///   BUTLER_LIVE_MODEL=1 swift test --filter LiveModelEvalTests
@Suite("Live on-device draft eval")
struct LiveModelEvalTests {
    private static let enabled = ProcessInfo.processInfo.environment["BUTLER_LIVE_MODEL"] == "1"

    @Test("on-device drafts of the business concept brief meet the rubric", .enabled(if: enabled))
    func conceptBrief() async throws {
        let model = OnDeviceGoalModel()
        guard await model.isAvailable() else {
            Issue.record("BUTLER_LIVE_MODEL=1 but the on-device model is unavailable")
            return
        }
        let registry = BlueprintRegistry(source: BundleBlueprintSource())
        let bp = try #require(registry.latest(id: "establish-business"))
        let stage = try #require(bp.stage("discovery"))
        let task = try #require(stage.tasks.first { $0.id == "draft_brief" })
        let spec = try #require(bp.document("concept_brief"))
        let answers: [CapabilityRequest.Answer] = [
            .init(questionID: "business_idea", prompt: "What business do you want to start?",
                  text: "A technology consultancy helping small accounting firms automate reporting", provenance: .userProvided),
            .init(questionID: "operating_region", prompt: "Where will the business operate?",
                  text: "Adelaide, South Australia", provenance: .userProvided),
            .init(questionID: "budget", prompt: "What is your starting budget?", text: "15000", provenance: .userProvided),
            .init(questionID: "commitment", prompt: "Is this full-time or a side venture?", text: "Side venture",
                  provenance: .userProvided)
        ]
        let request = CapabilityRequest(goalTitle: "Reporting consultancy", stageID: stage.id, stageName: stage.name,
                                        task: task, generation: 0, answers: answers, sources: [], targets: [spec])
        let router = CapabilityRouter(adapters: [ModelDraftAdapter(capability: .draftSection, model: model)],
                                      timeoutSeconds: 180)
        let result = try await router.run(request).get()
        let sections = try #require(result.drafts["concept_brief"])
        let score = DraftRubric.score(sections, spec: spec, request: request)
        for section in sections { print("LIVE_DRAFT [\(section.id)] \(section.text)") } // synthetic inputs only
        print("LIVE_EVAL concept_brief completeness=\(score.completeness) provenance=\(score.provenanceCoverage) "
              + "grounded=\(score.groundedFigures) overall=\(score.overall) invented=\(score.inventedFigures)")
        #expect(score.completeness == 1)
        #expect(score.provenanceCoverage == 1)
        #expect(score.overall >= DraftRubric.passMark, "invented figures: \(score.inventedFigures)")
    }
}
