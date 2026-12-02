import ButlerCore
@testable import ButlerMacHostKit
import Foundation
import Testing

@Suite("Goal presentation copy (guided-goals G6.6, G6.7)")
struct GoalPresentationTests {
    @Test("every status has an icon and text, so state never relies on colour alone")
    func statuses() {
        let stage = StageDisplayState.allCases.map(GoalPresentation.status)
        let docs = DocumentStatus.allCases.map(GoalPresentation.documentStatus)
        let phases = [GoalPhase.discovery, .planProposed, .active, .completed].map(GoalPresentation.phase)
        for status in stage + docs + phases {
            #expect(!status.title.isEmpty && !status.systemName.isEmpty)
        }
        #expect(Set(stage.map(\.title)).count == stage.count, "stage states are distinguishable by text")
        #expect(GoalCapability.allCases.allSatisfy { !GoalPresentation.capability($0).isEmpty })
        #expect(Provenance.allCases.allSatisfy { !GoalPresentation.provenance($0).isEmpty })
    }

    @Test("every refusal has plain copy without paths, ids, or internal names")
    func errors() throws {
        let bp = try HostGoalFixtures.blueprint()
        let transitions: [GoalTransitionError] = [
            .blueprintMismatch, .invalidTitle, .wrongPhase(expected: [.active], actual: .discovery),
            .invalidAnswer(.empty), .invalidAnswer(.notAChoice), .invalidAnswer(.notANumber), .invalidAnswer(.notADate),
            .invalidAnswer(.tooLong(max: 10)), .invalidAnswer(.unknownQuestion("q")), .invalidAnswer(.modelCannotAnswer),
            .missingRequiredAnswers(["a"]), .missingRequiredAnswers(["a", "b"]), .unknownStage("x"), .stageNotInPlan("x"),
            .notRemovable("discovery"), .illegalTransition(stage: "x", from: .ready, action: .approve),
            .notReady(stage: "review", waitingOn: ["financials"]), .staleGeneration(expected: 1, got: 2),
            .professionalReviewNotAcknowledged, .unconfirmedAssumptions(["a"]), .unconfirmedAssumptions(["a", "b"]),
            .revisionLimitReached(max: 3)
        ]
        let coordinator: [GoalCoordinatorError] = [
            .goalNotFound, .blueprintNotFound, .storage, .stageNotEditable("financials"),
            .documentsNotReady([.missingDocument(document: "concept_brief")]), .documentsNotReady([]),
            .version(.unchanged), .version(.emptySection("s")), .version(.sectionTooLong("s")), .version(.noVersion),
            .version(.unknownSection("s")),
            .capability(.manualOnly), .capability(.unavailable), .capability(.timedOut), .capability(.cancelled),
            .capability(.invalidOutput("detail")), .capability(.failed)
        ] + transitions.map(GoalCoordinatorError.transition)
        for error in coordinator {
            let text = GoalPresentation.message(for: error, blueprint: bp)
            #expect(!text.isEmpty)
            #expect(!text.contains("/") && !text.contains("detail") && !text.contains("Error"), "\(error): \(text)")
        }
        #expect(GoalPresentation.message(for: .notReady(stage: "review", waitingOn: ["financials"]), blueprint: bp)
            == "Final review is waiting on Financial planning.")
    }

    @Test("decisions and document issues name things the way the blueprint does")
    func decisionsAndIssues() throws {
        let bp = try HostGoalFixtures.blueprint()
        #expect(GoalPresentation.decision(.reviewStage("financials"), blueprint: bp) == "Review Financial planning")
        #expect(GoalPresentation.decision(.answerRequired("structure"), blueprint: bp) == "Answer: How will it operate?")
        #expect(GoalPresentation.decision(.approvePlan, blueprint: bp) == "Approve the proposed plan")
        #expect(GoalPresentation.decision(.confirmAssumption("budget"), blueprint: bp).contains("Starting budget?"))
        #expect(GoalPresentation.decision(.revisitStale("review"), blueprint: bp).hasPrefix("Revisit Final review"))
        #expect(GoalPresentation.issue(.missingSection(document: "concept_brief", section: "summary"), blueprint: bp)
            == "Business concept brief: “Summary” is empty.")
        #expect(GoalPresentation.issue(.unconfirmedSection(document: "concept_brief", section: "objectives"), blueprint: nil)
            == "concept_brief: confirm or edit “objectives”.")
        #expect(GoalPresentation.issue(.figureMismatch(label: "Rate", documents: ["a", "b"], values: ["1", "2"]), blueprint: bp)
            == "“Rate” differs between documents (1 vs 2).")
    }
}
