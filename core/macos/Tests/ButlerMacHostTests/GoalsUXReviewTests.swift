import ButlerCore
@testable import ButlerMacHostKit
import Foundation
import Testing

/// Regression guards for the Guided Goals UX review (SUN-61): explicit choice, no silent loss of
/// input, visible consent information, announced results, cancellable drafting, honest copy.

private final class Announcements: @unchecked Sendable {
    var spoken: [String] = []
}

/// A model that never finishes on its own, so a draft stays in flight until cancelled.
private struct SlowModel: GoalModelPort {
    func isAvailable() async -> Bool { true }
    func generate(instructions: String, prompt: String) async throws -> String {
        try await Task.sleep(nanoseconds: 60_000_000_000)
        return ""
    }
}

@Suite("Guided Goals UX review fixes")
@MainActor
struct GoalsUXReviewTests {
    private func make(
        repository: InMemoryGoalRepository = InMemoryGoalRepository(),
        model: any GoalModelPort = SlowModel(),
        announcements: Announcements = Announcements()
    ) -> GoalsViewModel {
        let router = CapabilityRouter(adapters: [ModelDraftAdapter(capability: .draftSection, model: model),
                                                 TemplateFillAdapter(), ChecklistAdapter(), ReconcileAdapter()],
                                      timeoutSeconds: 60)
        let coordinator = GoalCoordinator(repository: repository,
                                          registry: BlueprintRegistry(source: BundleBlueprintSource()),
                                          router: router, now: { 1 }, rememberGoals: { true })
        return GoalsViewModel(coordinator: coordinator,
                              exporter: GoalDocumentExporter(authorizedFolders: { [] }),
                              defaults: UserDefaults(suiteName: "butler.ux.\(UUID().uuidString)")!,
                              announce: { announcements.spoken.append($0) })
    }

    private func activeProject(_ vm: GoalsViewModel) async {
        await vm.start(blueprintID: "project-launch", title: "Relaunch")
        for (q, a) in [("project_goal", "Ship"), ("stakeholders", "Me"), ("delivery_style", "Fixed scope")] {
            await vm.send(.answer(questionID: q, text: a, provenance: .userProvided))
        }
        await vm.send(.proposePlan)
        await vm.send(.approvePlan)
        await vm.send(.startStage("scope"))
    }

    // MARK: Library "Start goal" asks for a name first (review item: should-fix 3)

    @Test("requesting a start from the Library names the goal first and creates nothing")
    func requestStartCreatesNothing() async {
        let vm = make()
        vm.requestStart(blueprintID: "project-launch")
        #expect(vm.pendingStart?.id == "project-launch")
        await vm.refresh()
        #expect(vm.goals.isEmpty, "no goal exists until the user names it and presses Start")
        vm.requestStart(blueprintID: "no-such-blueprint")
        #expect(vm.pendingStart == nil)
    }

    // MARK: Escape / back never silently discards typing (blocker 2)

    @Test("closing with unsaved edits asks first and keeps the goal open")
    func closeWithUnsavedEditsAsks() async {
        let vm = make()
        await vm.start(blueprintID: "project-launch", title: "Relaunch")
        vm.markEdited("answer.project_goal")
        #expect(vm.hasUnsavedEdits)
        vm.requestClose()
        #expect(vm.confirmingDiscard)
        #expect(vm.workspace != nil, "the goal stays open until the user chooses to discard")

        vm.markSaved("answer.project_goal")
        #expect(!vm.hasUnsavedEdits)
        vm.confirmingDiscard = false
        vm.requestClose()
        #expect(!vm.confirmingDiscard)
        #expect(vm.workspace == nil, "nothing unsaved, so back closes straight away")
    }

    @Test("discarding closes the goal and forgets the unsaved edits")
    func discardCloses() async {
        let vm = make()
        await vm.start(blueprintID: "project-launch", title: "Relaunch")
        vm.markEdited("section.charter.purpose")
        vm.requestClose()
        vm.close()
        #expect(vm.workspace == nil)
        #expect(!vm.hasUnsavedEdits)
        #expect(!vm.confirmingDiscard)
    }

    // MARK: Results are announced and don't linger (should-fix 5)

    @Test("errors and confirmations are announced; an old confirmation clears on the next action")
    func messagesAnnouncedAndCleared() async {
        let spoken = Announcements()
        let vm = make(announcements: spoken)
        await vm.start(blueprintID: "project-launch", title: "Relaunch")
        await vm.send(.proposePlan)
        #expect(spoken.spoken.last == "Answer 3 required questions first.")

        vm.infoMessage = "Exported Relaunch - Project charter.md."
        #expect(spoken.spoken.last == "Exported Relaunch - Project charter.md.")
        await vm.send(.answer(questionID: "project_goal", text: "Ship", provenance: .userProvided))
        #expect(vm.infoMessage == nil, "a confirmation from an earlier action is cleared")
    }

    // MARK: Drafting can be stopped (should-fix 7)

    @Test("stopping a draft cancels it, says so, and unlocks the task list")
    func cancelDraft() async throws {
        let vm = make()
        await activeProject(vm)
        let running = Task { await vm.run(stageID: "scope", taskID: "draft_charter") }
        for _ in 0..<200 where vm.runningTaskID == nil { await Task.yield() }
        #expect(vm.runningTaskID == "draft_charter")
        vm.cancelRun()
        await running.value
        #expect(vm.runningTaskID == nil)
        #expect(vm.errorMessage == "Drafting was cancelled.")
    }

    // MARK: Reused answers are visible and confirmed (should-fix 2)

    @Test("reusing answers says how many were copied as assumptions")
    func reuseAnswersReportsCount() async throws {
        let repo = InMemoryGoalRepository()
        let blueprint = try #require(BlueprintRegistry(source: BundleBlueprintSource()).latest(id: "project-launch"))
        try await repo.saveEpisode(GoalEpisode(
            goalID: "old", blueprintID: "project-launch", blueprintVersion: blueprint.version, title: "Old",
            completedAtMs: 1, confirmedAnswers: ["project_goal": "Ship v1", "stakeholders": "Ops"],
            deferredOrAssumed: [], revisions: [:], includedStages: []))
        let vm = make(repository: repo)
        await vm.start(blueprintID: "project-launch", title: "Next")
        await vm.reuseAnswers(fromGoal: "old")
        #expect(vm.workspace?.goal.answers["project_goal"]?.provenance == .assumed)
        #expect(vm.infoMessage == "Copied 2 answers as assumptions. Confirm each one before work relies on it.")
    }

    @Test("a question field picks up a changed answer unless the user is mid-edit")
    func questionFieldSync() {
        #expect(GoalPresentation.syncedDraft(draft: "", previous: nil, incoming: "Ship v1") == "Ship v1")
        #expect(GoalPresentation.syncedDraft(draft: "Ship", previous: "Ship", incoming: "Ship v2") == "Ship v2")
        #expect(GoalPresentation.syncedDraft(draft: "My typing", previous: "Ship", incoming: "Ship v2") == "My typing")
    }

    // MARK: Honest copy and visible consent information (blocker 3, should-fix 1)

    @Test("the assumption action says what it does")
    func assumptionCopy() {
        #expect(GoalPresentation.saveAsAssumption == "Save as assumption")
        #expect(!GoalPresentation.discoverySubtitle.contains("ask Butler to assume"))
        #expect(GoalPresentation.discoverySubtitle.contains("assumption"))
    }

    @Test("changing an answer shows, in text, which documents it affects")
    func answerImpactIsText() async throws {
        let vm = make()
        await activeProject(vm)
        let ws = try #require(vm.workspace)
        let impact = GoalPresentation.answerImpact(questionID: "project_goal", workspace: ws)
        #expect(impact.contains("Project charter"))
        let none = GoalPresentation.answerImpact(questionID: "no-such-question", workspace: ws)
        #expect(none == "No documents depend on this answer.")
    }
}
