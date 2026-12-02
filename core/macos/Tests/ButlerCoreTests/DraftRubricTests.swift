import ButlerCore
import Foundation
import Testing

@Suite("Draft rubric (guided-goals G8.3)")
struct DraftRubricTests {
    private func request(_ bp: GoalBlueprint, answers: [(String, String)] = []) throws -> CapabilityRequest {
        let stage = try #require(bp.stage("discovery"))
        return CapabilityRequest(
            goalTitle: "G", stageID: "discovery", stageName: "Discovery", task: stage.tasks[1], generation: 0,
            answers: answers.map { .init(questionID: $0.0, prompt: $0.0, text: $0.1, provenance: .userProvided) },
            sources: [], targets: [try #require(bp.document("concept_brief"))])
    }

    @Test("the deterministic template draft meets the pass mark")
    func templatePasses() async throws {
        let bp = try GoalFixtures.blueprint()
        let req = try request(bp, answers: [("budget", "15000")])
        let draft = try await TemplateFillAdapter().run(req).drafts["concept_brief"] ?? []
        let score = DraftRubric.score(draft, spec: req.targets[0], request: req)
        #expect(score.overall >= DraftRubric.passMark)
        #expect(score.inventedFigures.isEmpty)
    }

    @Test("invented figures, missing sections, and user-claimed drafts lower the score")
    func penalties() throws {
        let bp = try GoalFixtures.blueprint()
        let req = try request(bp, answers: [("budget", "$15,000")])
        let invented = [DocumentSection(id: "summary", text: "Revenue of 250,000 in 2027 on a 15,000 budget",
                                        provenance: .modelEstimate)]
        let score = DraftRubric.score(invented, spec: req.targets[0], request: req)
        #expect(score.completeness == 0.5)
        #expect(score.inventedFigures == ["2027", "250000"])
        #expect(score.groundedFigures == 1.0 / 3.0)
        let claimed = [DocumentSection(id: "summary", text: "x", provenance: .userProvided),
                       DocumentSection(id: "objectives", text: "y", provenance: .modelEstimate)]
        #expect(DraftRubric.score(claimed, spec: req.targets[0], request: req).provenanceCoverage == 0.5)
        #expect(score.overall < DraftRubric.passMark)
    }

    @Test("a section that only echoes its heading or dangles is not complete (found in the live eval)")
    func headingEchoIsIncomplete() throws {
        let bp = try GoalFixtures.blueprint()
        let req = try request(bp)
        let echoed = [DocumentSection(id: "summary", text: "Summary", provenance: .modelEstimate),
                      DocumentSection(id: "objectives", text: "The founder objectives include:", provenance: .modelEstimate)]
        #expect(DraftRubric.score(echoed, spec: req.targets[0], request: req).completeness == 0)
        #expect(GoalPrompts.isHeadingEcho("## Constraints:", of: "Constraints"))
        #expect(GoalPrompts.isHeadingEcho("**constraints**", of: "Constraints"))
        #expect(!GoalPrompts.isHeadingEcho("Constraints are tight", of: "Constraints"))
        #expect(GoalPrompts.clean("## Summary\nWe help small firms.", sectionTitle: "Summary") == "We help small firms.")
        #expect(GoalPrompts.clean("Summary", sectionTitle: "Summary").isEmpty, "a bare heading is dropped, not kept")
    }

    @Test("a drop beyond the tolerance is a regression")
    func regression() {
        #expect(DraftRubric.isRegression(current: 0.84, previous: 0.9))
        #expect(!DraftRubric.isRegression(current: 0.86, previous: 0.9))
        #expect(!DraftRubric.isRegression(current: 0.95, previous: 0.9))
    }
}
