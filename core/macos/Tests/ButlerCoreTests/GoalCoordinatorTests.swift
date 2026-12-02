import ButlerCore
import Foundation
import Testing

struct FakeGoalModel: GoalModelPort {
    var available = true
    var reply: @Sendable (String) -> String = { prompt in "Draft for " + (prompt.split(separator: "\n").dropFirst(2).first.map(String.init) ?? "") }
    func isAvailable() async -> Bool { available }
    func generate(instructions: String, prompt: String) async throws -> String { reply(prompt) }
}

private struct ScriptedAdapter: CapabilityAdapter {
    let capability: GoalCapability
    var delayNanos: UInt64 = 0
    var result: CapabilityResult
    var hook: (@Sendable () async -> Void)?
    func isAvailable() async -> Bool { true }
    func run(_ request: CapabilityRequest) async throws -> CapabilityResult {
        await hook?()
        if delayNanos > 0 { try await Task.sleep(nanoseconds: delayNanos) }
        return result
    }
}

private struct BlueprintsInMemory: BlueprintSource {
    func load() throws -> [BlueprintSourceEntry] {
        [BlueprintSourceEntry(name: "full.json", data: try GoalFixtures.data("valid", "full"))]
    }
}

private func request(_ bp: GoalBlueprint, task: String = "draft_brief") throws -> CapabilityRequest {
    let stage = try #require(bp.stage("discovery"))
    let spec = try #require(stage.tasks.first { $0.id == task })
    return CapabilityRequest(goalTitle: "Consultancy", stageID: "discovery", stageName: "Discovery", task: spec,
                             generation: 0, answers: [], sources: [], targets: [try #require(bp.document("concept_brief"))])
}

@Suite("Capability routing")
struct CapabilityRouterTests {
    @Test("tasks without an adapter are manual; an unavailable model says so")
    func manualAndUnavailable() async throws {
        let bp = try GoalFixtures.blueprint()
        let router = CapabilityRouter(adapters: [ModelDraftAdapter(capability: .draftSection, model: FakeGoalModel(available: false))])
        #expect(await router.run(try request(bp, task: "define_objectives")) == .failure(.manualOnly))
        #expect(await router.run(try request(bp)) == .failure(.unavailable))
        #expect(await router.availability(of: .userInput).failureValue == .manualOnly)
    }

    @Test("slow adapters time out")
    func timeout() async throws {
        let bp = try GoalFixtures.blueprint()
        let slow = ScriptedAdapter(capability: .draftSection, delayNanos: 2_000_000_000, result: CapabilityResult())
        let router = CapabilityRouter(adapters: [slow], timeoutSeconds: 0.05)
        #expect(await router.run(try request(bp)) == .failure(.timedOut))
    }

    @Test("output outside the contract is rejected whole")
    func invalidOutput() async throws {
        let bp = try GoalFixtures.blueprint()
        let req = try request(bp)
        func check(_ drafts: [String: [DocumentSection]], _ notes: [String] = []) -> Bool {
            if case .failure(.invalidOutput) = CapabilityRouter.validate(CapabilityResult(drafts: drafts, notes: notes), for: req) {
                return true
            }
            return false
        }
        #expect(check(["financial_model": [DocumentSection(id: "forecast", text: "x", provenance: .modelEstimate)]]))
        #expect(check(["concept_brief": [DocumentSection(id: "pricing", text: "x", provenance: .modelEstimate)]]))
        #expect(check(["concept_brief": [DocumentSection(id: "summary", text: "x", provenance: .userProvided)]]))
        #expect(check(["concept_brief": [DocumentSection(id: "summary", text: "  ", provenance: .modelEstimate)]]))
        #expect(check([:], Array(repeating: "n", count: CapabilityRouter.maxNotes + 1)))
        #expect(!check(["concept_brief": [DocumentSection(id: "summary", text: "ok", provenance: .modelEstimate)]]))
    }

    @Test("deterministic adapters draft every target section as recommendations")
    func deterministicAdapters() async throws {
        let bp = try GoalFixtures.blueprint()
        var req = try request(bp)
        req = CapabilityRequest(goalTitle: req.goalTitle, stageID: req.stageID, stageName: req.stageName, task: req.task,
                                generation: 0,
                                answers: [.init(questionID: "budget", prompt: "Starting budget?", text: "5000", provenance: .assumed)],
                                sources: [], targets: req.targets)
        let filled = try await TemplateFillAdapter().run(req)
        let sections = try #require(filled.drafts["concept_brief"])
        #expect(sections.map(\.id) == ["summary", "objectives"])
        #expect(sections.allSatisfy { $0.provenance == .recommendation })
        #expect(sections[0].text.contains("Two paragraphs.") && sections[0].text.contains("Starting budget? 5000 (assumed)"))
        let checklist = try await ChecklistAdapter().run(req)
        #expect(checklist.drafts["concept_brief"]?.first?.text == "- [ ] Two paragraphs.")
    }

    @Test("the model drafts one section at a time from declared facts only")
    func modelDrafts() async throws {
        let bp = try GoalFixtures.blueprint()
        let req = try request(bp)
        let model = FakeGoalModel(reply: { prompt in "Here is your section:\n“" + (prompt.contains("Section: Summary") ? "S" : "O") + "”" })
        let result = try await ModelDraftAdapter(capability: .draftSection, model: model).run(req)
        #expect(result.drafts["concept_brief"]?.map(\.text) == ["S", "O"])
        #expect(result.drafts["concept_brief"]?.allSatisfy { $0.provenance == .modelEstimate } == true)
        let prompt = GoalPrompts.section(bp.document("concept_brief")!.sections[0], of: bp.document("concept_brief")!, request: req)
        #expect(prompt.contains("Guidance: Two paragraphs."))
        #expect(GoalPrompts.instructions.contains("qualified professional"))
    }

    @Test("reconcile reports conflicting figures as notes")
    func reconcile() async throws {
        let bp = try GoalFixtures.blueprint()
        let base = try request(bp, task: "define_objectives")
        let req = CapabilityRequest(
            goalTitle: "G", stageID: "review", stageName: "Review", task: base.task, generation: 0, answers: [],
            sources: [.init(documentID: "a", name: "Brief", sections: [(title: "S", text: "Rate: 150")]),
                      .init(documentID: "b", name: "Model", sections: [(title: "S", text: "Rate: 200")])],
            targets: [])
        let notes = try await ReconcileAdapter().run(req).notes
        #expect(notes == ["“Rate” differs between documents (Brief: 150; Model: 200)."])
    }
}

@Suite("Goal coordinator")
struct GoalCoordinatorTests {
    private func coordinator(
        adapters: [any CapabilityAdapter] = [ModelDraftAdapter(capability: .draftSection, model: FakeGoalModel()),
                                             TemplateFillAdapter(), ChecklistAdapter(), ReconcileAdapter()],
        repository: InMemoryGoalRepository = InMemoryGoalRepository()
    ) -> GoalCoordinator {
        let clock = Clock()
        return GoalCoordinator(repository: repository, registry: BlueprintRegistry(source: BlueprintsInMemory()),
                               router: CapabilityRouter(adapters: adapters), now: { clock.tick() }, makeID: { "goal-1" })
    }

    private final class Clock: @unchecked Sendable {
        private var value: Int64 = 0
        private let lock = NSLock()
        func tick() -> Int64 { lock.lock(); defer { lock.unlock() }; value += 1; return value }
    }

    private func activeGoal(_ c: GoalCoordinator) async throws -> GoalWorkspace {
        _ = try await c.startGoal(blueprintID: "fixture-business", title: "  My consultancy ").get()
        for event: GoalEvent in [
            .answer(questionID: "business_idea", text: "Tech consultancy", provenance: .userProvided),
            .answer(questionID: "structure", text: "Sole trader", provenance: .userProvided),
            .proposePlan, .approvePlan, .startStage("discovery")
        ] { _ = try await c.apply(event, goalID: "goal-1").get() }
        return try await c.workspace(goalID: "goal-1").get()
    }

    @Test("a stage goes from draft to approved only after the user confirms every section")
    func draftConfirmApprove() async throws {
        let c = coordinator()
        let ws = try await activeGoal(c)
        #expect(ws.goal.title == "My consultancy")
        let (drafted, _) = try await c.runTask(goalID: "goal-1", stageID: "discovery", taskID: "draft_brief").get()
        let doc = try #require(drafted.documents["concept_brief"])
        #expect(doc.latest?.sections.allSatisfy { $0.provenance == .modelEstimate } == true)
        #expect(drafted.goal.stages["discovery"]?.state == .inProgress, "drafting never moves the stage")

        let started = try #require(drafted.goal.stages["discovery"]?.startedAtGeneration)
        _ = try await c.apply(.submitForReview("discovery", generation: started), goalID: "goal-1").get()
        let refused = await c.apply(.approveStage("discovery", acknowledgedProfessionalReview: false), goalID: "goal-1")
        #expect(refused == .failure(.documentsNotReady([
            .unconfirmedSection(document: "concept_brief", section: "summary"),
            .unconfirmedSection(document: "concept_brief", section: "objectives")
        ])))
        _ = try await c.editDocument(goalID: "goal-1", documentID: "concept_brief", sectionIDs: ["summary"],
                                     text: "We advise small firms.").get()
        _ = try await c.editDocument(goalID: "goal-1", documentID: "concept_brief", sectionIDs: ["objectives"], text: nil).get()
        let approved = try await c.apply(.approveStage("discovery", acknowledgedProfessionalReview: false), goalID: "goal-1").get()
        #expect(approved.displayState("discovery") == .approved)
        #expect(approved.documents["concept_brief"]?.approvedVersion == 3)
        #expect(approved.documentStatus("concept_brief") == .approved)
    }

    @Test("manual tasks and stages that are not in progress cannot be run")
    func runGuards() async throws {
        let c = coordinator()
        _ = try await activeGoal(c)
        #expect(await c.runTask(goalID: "goal-1", stageID: "discovery", taskID: "define_objectives").failureValue
            == .capability(.manualOnly))
        #expect(await c.runTask(goalID: "goal-1", stageID: "financials", taskID: "model").failureValue
            == .stageNotEditable("financials"))
        #expect(await c.editDocument(goalID: "goal-1", documentID: "financial_model", sectionIDs: ["forecast"], text: "x").failureValue
            == .stageNotEditable("financials"))
        #expect(await c.workspace(goalID: "nope").failureValue == .goalNotFound)
        #expect(await c.startGoal(blueprintID: "nope", title: "x").failureValue == .blueprintNotFound)
    }

    @Test("drafts that finish after the stage went stale are discarded")
    func staleDraftDiscarded() async throws {
        let repository = InMemoryGoalRepository()
        let holder = CoordinatorHolder()
        let racing = ScriptedAdapter(
            capability: .draftSection,
            result: CapabilityResult(drafts: ["concept_brief": [DocumentSection(id: "summary", text: "Late", provenance: .modelEstimate)]]),
            hook: {
                // While the model runs, the user restarts the stage from a newer generation.
                guard let c = await holder.coordinator else { return }
                _ = await c.apply(.answer(questionID: "business_idea", text: "Bakery", provenance: .userProvided), goalID: "goal-1")
                _ = await c.apply(.reopenStage("discovery"), goalID: "goal-1")
            })
        let c = coordinator(adapters: [racing], repository: repository)
        await holder.set(c)
        _ = try await activeGoal(c)
        let result = await c.runTask(goalID: "goal-1", stageID: "discovery", taskID: "draft_brief")
        guard case .failure(.transition(.staleGeneration)) = result else {
            Issue.record("expected a stale-generation refusal, got \(result)")
            return
        }
        #expect(try await repository.listDocuments(goalID: "goal-1").isEmpty)
    }

    @Test("figures the user never gave are flagged when a draft lands")
    func inventedFigureWarning() async throws {
        let model = FakeGoalModel(reply: { _ in "Serves firms with fewer than 25 staff." })
        let c = coordinator(adapters: [ModelDraftAdapter(capability: .draftSection, model: model)])
        _ = try await activeGoal(c)
        let (_, notes) = try await c.runTask(goalID: "goal-1", stageID: "discovery", taskID: "draft_brief").get()
        #expect(notes == ["Check these figures in Business concept brief; they weren't in your answers: 25."])
    }

    @Test("deleting a goal removes its documents")
    func delete() async throws {
        let repository = InMemoryGoalRepository()
        let c = coordinator(repository: repository)
        _ = try await activeGoal(c)
        _ = try await c.runTask(goalID: "goal-1", stageID: "discovery", taskID: "draft_brief").get()
        #expect(try await repository.listDocuments(goalID: "goal-1").count == 1)
        _ = try await c.deleteGoal(id: "goal-1").get()
        #expect(try await repository.listGoals().isEmpty)
        #expect(try await repository.listDocuments(goalID: "goal-1").isEmpty)
    }
}

actor CoordinatorHolder {
    private(set) var coordinator: GoalCoordinator?
    func set(_ c: GoalCoordinator) { coordinator = c }
}

extension Result {
    var failureValue: Failure? {
        if case let .failure(error) = self { return error }
        return nil
    }
}
