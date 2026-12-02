import ButlerCore
@testable import ButlerMacHostKit
import Foundation
import Testing

private actor AuditLog {
    var events: [String] = []
    func append(_ type: String) { events.append(type) }
}

private struct NoModel: GoalModelPort {
    func isAvailable() async -> Bool { false }
    func generate(instructions: String, prompt: String) async throws -> String { "" }
}

@Suite("Goals view model")
@MainActor
struct GoalsViewModelTests {
    private func make(folder: String = NSTemporaryDirectory(), log: AuditLog = AuditLog()) -> GoalsViewModel {
        let defaults = UserDefaults(suiteName: "butler.goals.tests.\(UUID().uuidString)")!
        let router = CapabilityRouter(adapters: [ModelDraftAdapter(capability: .draftSection, model: NoModel()),
                                                 TemplateFillAdapter(), ChecklistAdapter(), ReconcileAdapter()])
        let coordinator = GoalCoordinator(repository: InMemoryGoalRepository(),
                                          registry: BlueprintRegistry(source: BundleBlueprintSource()),
                                          router: router, now: { 1 })
        return GoalsViewModel(coordinator: coordinator,
                              exporter: GoalDocumentExporter(authorizedFolders: { [folder] }),
                              defaults: defaults, audit: { type, _ in await log.append(type) })
    }

    @Test("a project goal runs from start to an exported, approved document")
    func endToEnd() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("butler-vm-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let log = AuditLog()
        let vm = make(folder: folder.path, log: log)
        #expect(vm.blueprints.count == 3)

        await vm.start(blueprintID: "project-launch", title: "Website relaunch")
        #expect(vm.goals.count == 1)
        #expect(vm.decisionCount == 3, "three required questions")
        #expect(vm.nextDecisionCue?.text == "Website relaunch · 3 decisions waiting")

        await vm.send(.proposePlan)
        #expect(vm.errorMessage == "Answer 3 required questions first.")
        await vm.send(.answer(questionID: "project_goal", text: "Relaunch the site", provenance: .userProvided))
        await vm.send(.answer(questionID: "stakeholders", text: "Marketing lead", provenance: .userProvided))
        await vm.send(.answer(questionID: "delivery_style", text: "Fixed scope", provenance: .userProvided))
        await vm.send(.proposePlan)
        await vm.send(.approvePlan)
        #expect(vm.workspace?.goal.plan?.excluded["iterations"] == .conditionNotMet)
        await vm.send(.startStage("scope"))

        await vm.run(stageID: "scope", taskID: "draft_charter")
        #expect(vm.errorMessage == "The on-device model isn't available, so write this section yourself.")
        for section in ["purpose", "scope", "stakeholders"] {
            await vm.editSection(documentID: "charter", sectionID: section, text: "Written by me: \(section)")
        }
        let started = try #require(vm.workspace?.goal.stages["scope"]?.startedAtGeneration)
        await vm.send(.submitForReview("scope", generation: started))
        await vm.send(.approveStage("scope", acknowledgedProfessionalReview: false))
        #expect(vm.workspace?.displayState("scope") == .approved)

        let path = try #require(await vm.export(documentID: "charter", folder: folder.path))
        #expect(try String(contentsOfFile: path, encoding: .utf8).contains("Written by me: purpose"))
        #expect(vm.infoMessage == "Exported Website relaunch - Project charter.md.")
        #expect(await log.events == ["goal.started", "goal.plan_approved", "goal.stage_approved", "goal.document_exported"])
    }

    @Test("template tasks draft, and approval waits for confirmed sections")
    func templateDraftNeedsConfirmation() async throws {
        let vm = make()
        await vm.start(blueprintID: "project-launch", title: "Plan")
        for (q, a) in [("project_goal", "Ship"), ("stakeholders", "Me"), ("delivery_style", "Iterative")] {
            await vm.send(.answer(questionID: q, text: a, provenance: .userProvided))
        }
        await vm.send(.proposePlan)
        await vm.send(.approvePlan)
        for stage in ["scope", "requirements"] {
            await vm.send(.startStage(stage))
            let spec = try #require(vm.workspace?.blueprint.document(stage == "scope" ? "charter" : "requirements"))
            for section in spec.sections {
                await vm.editSection(documentID: spec.id, sectionID: section.id, text: "Mine")
            }
            await vm.send(.submitForReview(stage, generation: vm.workspace!.goal.stages[stage]!.startedAtGeneration!))
            await vm.send(.approveStage(stage, acknowledgedProfessionalReview: false))
        }
        await vm.send(.startStage("iterations"))
        await vm.run(stageID: "iterations", taskID: "plan_iterations")
        #expect(vm.workspace?.documents["iteration_plan"]?.latest?.sections.allSatisfy { $0.provenance == .recommendation } == true)
        await vm.send(.submitForReview("iterations", generation: vm.workspace!.goal.stages["iterations"]!.startedAtGeneration!))
        await vm.send(.approveStage("iterations", acknowledgedProfessionalReview: false))
        #expect(vm.errorMessage == "Not ready to approve. Iteration plan: confirm or edit “Cadence and ceremonies”.")
        await vm.confirm(documentID: "iteration_plan", sectionIDs: ["cadence", "first_iterations"])
        await vm.send(.approveStage("iterations", acknowledgedProfessionalReview: false))
        #expect(vm.workspace?.displayState("iterations") == .approved)
    }

    @Test("the panel cue respects the Goals switch, and deleting clears everything")
    func cueAndDelete() async throws {
        let vm = make()
        await vm.start(blueprintID: "learning-programme", title: "Learn Swift")
        #expect(vm.nextDecisionCue != nil)
        vm.enabled = false
        #expect(vm.nextDecisionCue == nil)
        await vm.deleteAll()
        #expect(vm.goals.isEmpty && vm.workspace == nil)
    }

    @Test("export errors are explained without paths")
    func exportMessages() {
        #expect(GoalsViewModel.exportMessage(.fileExists) == "A different file with that name already exists. Butler won't overwrite it.")
        #expect(!GoalsViewModel.exportMessage(.notAuthorized).contains("/"))
    }
}
