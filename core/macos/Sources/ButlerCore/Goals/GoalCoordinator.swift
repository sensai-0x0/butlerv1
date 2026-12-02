import Foundation

/// A goal with everything needed to show it.
public struct GoalWorkspace: Sendable, Equatable {
    public let goal: GoalInstance
    public let blueprint: GoalBlueprint
    public let documents: [String: GoalDocument]

    public init(goal: GoalInstance, blueprint: GoalBlueprint, documents: [String: GoalDocument]) {
        self.goal = goal
        self.blueprint = blueprint
        self.documents = documents
    }

    public var decisions: [GoalDecision] { GoalProgress.pendingDecisions(goal, blueprint: blueprint) }

    public func displayState(_ stageID: String) -> StageDisplayState? {
        GoalProgress.displayState(of: stageID, in: goal, blueprint: blueprint)
    }

    public func documentStatus(_ documentID: String) -> DocumentStatus {
        GoalDocument.status(of: documentID, documents: documents, goal: goal, blueprint: blueprint)
    }

    /// Blocking document issues for approving `stageID`, plus cross-document figure warnings.
    public func approvalIssues(_ stageID: String) -> [DocumentChecks.Issue] {
        DocumentChecks.approvalIssues(for: stageID, documents: documents, blueprint: blueprint)
            + DocumentChecks.figureMismatches(in: documents)
    }
}

public enum GoalCoordinatorError: Error, Equatable, Sendable {
    case goalNotFound
    case blueprintNotFound
    case transition(GoalTransitionError)
    case documentsNotReady([DocumentChecks.Issue])
    case capability(CapabilityError)
    case version(DocumentVersioning.VersionError)
    case stageNotEditable(String)
    case storage
}

/// The Guided Goals application service (guided-goals G4, G5). Owns no state of its own beyond
/// its ports: every operation loads, applies a pure transition, and saves. Model work runs outside
/// the actor's critical section and is re-checked against the latest goal before anything is kept.
public actor GoalCoordinator {
    private let repository: any GoalRepository
    private let registry: BlueprintRegistry
    private let router: CapabilityRouter
    private let now: @Sendable () -> Int64
    private let makeID: @Sendable () -> String
    /// Local-learning consent. Episodes are recorded only while this returns true (ADR-0010).
    private let rememberGoals: @Sendable () async -> Bool

    public init(
        repository: any GoalRepository, registry: BlueprintRegistry, router: CapabilityRouter,
        now: @escaping @Sendable () -> Int64, makeID: @escaping @Sendable () -> String = { UUID().uuidString },
        rememberGoals: @escaping @Sendable () async -> Bool = { false }
    ) {
        self.repository = repository
        self.registry = registry
        self.router = router
        self.now = now
        self.makeID = makeID
        self.rememberGoals = rememberGoals
    }

    public nonisolated var blueprints: [GoalBlueprint] { registry.list() }

    public func goals() async throws -> [GoalInstance] {
        try await repository.listGoals()
    }

    public func startGoal(blueprintID: String, title: String) async -> Result<GoalWorkspace, GoalCoordinatorError> {
        guard let blueprint = registry.latest(id: blueprintID) else { return .failure(.blueprintNotFound) }
        let draft = GoalInstance(id: makeID(), blueprint: blueprint, title: blueprint.name, nowMs: now())
        switch GoalStateMachine.apply(.rename(title), to: draft, blueprint: blueprint, nowMs: now()) {
        case let .failure(error): return .failure(.transition(error))
        case let .success(goal): return await save(goal, blueprint: blueprint, documents: [:])
        }
    }

    public func workspace(goalID: String) async -> Result<GoalWorkspace, GoalCoordinatorError> {
        do {
            guard let goal = try await repository.loadGoal(id: goalID) else { return .failure(.goalNotFound) }
            guard let blueprint = registry.blueprint(id: goal.blueprintID, version: goal.blueprintVersion) else {
                return .failure(.blueprintNotFound)
            }
            return .success(GoalWorkspace(goal: goal, blueprint: blueprint,
                                          documents: try await repository.listDocuments(goalID: goalID)))
        } catch {
            return .failure(.storage)
        }
    }

    /// Applies a user event. Approving a stage also requires its documents to be complete and
    /// confirmed, and records which version was approved.
    public func apply(_ event: GoalEvent, goalID: String) async -> Result<GoalWorkspace, GoalCoordinatorError> {
        let loaded = await workspace(goalID: goalID)
        guard case let .success(ws) = loaded else { return loaded }
        if case let .approveStage(stageID, _) = event {
            let blocking = DocumentChecks.approvalIssues(for: stageID, documents: ws.documents, blueprint: ws.blueprint)
            if !blocking.isEmpty, ws.displayState(stageID) == .awaitingReview {
                return .failure(.documentsNotReady(blocking))
            }
        }
        switch GoalStateMachine.apply(event, to: ws.goal, blueprint: ws.blueprint, nowMs: now()) {
        case let .failure(error):
            return .failure(.transition(error))
        case let .success(goal):
            var documents = ws.documents
            if case let .approveStage(stageID, _) = event {
                for docID in ws.blueprint.stage(stageID)?.outputs ?? [] {
                    let latestNumber = documents[docID]?.latest?.number
                    documents[docID]?.approvedVersion = latestNumber
                }
            }
            let saved = await save(goal, blueprint: ws.blueprint, documents: documents, changed: Set(documents.keys))
            if case .success = saved, goal.phase == .completed, ws.goal.phase != .completed {
                await remember(goal)
            }
            return saved
        }
    }

    /// Finished goals the user let Butler remember, newest first.
    public func episodes() async -> [GoalEpisode] {
        guard await rememberGoals() else { return [] }
        return (try? await repository.listEpisodes()) ?? []
    }

    /// Blueprint improvement proposals derived from remembered goals. Read-only (G7.4).
    public func learnings() async -> [GoalLearning] {
        let remembered = await episodes()
        return registry.list().flatMap { GoalLearnings.propose(from: remembered, blueprint: $0) }
    }

    /// Reuses confirmed answers from a finished goal the user chose. Each becomes an assumption the
    /// user must confirm; questions already answered are left alone (G7.3).
    public func prefill(goalID: String, fromEpisode episodeGoalID: String) async -> Result<GoalWorkspace, GoalCoordinatorError> {
        let loaded = await workspace(goalID: goalID)
        guard case let .success(ws) = loaded else { return loaded }
        guard ws.goal.phase == .discovery,
              let episode = await episodes().first(where: { $0.goalID == episodeGoalID })
        else { return .failure(.transition(.wrongPhase(expected: [.discovery], actual: ws.goal.phase))) }
        var goal = ws.goal
        for (questionID, text) in GoalLearnings.prefill(from: episode, for: ws.blueprint)
        where goal.answers[questionID]?.satisfiesRequirement != true {
            if case let .success(next) = GoalStateMachine.apply(
                .answer(questionID: questionID, text: text, provenance: .assumed), to: goal, blueprint: ws.blueprint, nowMs: now()
            ) { goal = next }
        }
        return await save(goal, blueprint: ws.blueprint, documents: ws.documents)
    }

    /// Draft figures that appear nowhere in the task's inputs, so the user checks them before
    /// confirming. On-device models can invent numbers (found in the live eval).
    static func figureWarnings(_ output: CapabilityResult, request: CapabilityRequest, blueprint: GoalBlueprint) -> [String] {
        output.drafts.keys.sorted().compactMap { docID in
            guard let spec = blueprint.document(docID), let sections = output.drafts[docID] else { return nil }
            let invented = DraftRubric.score(sections, spec: spec, request: request).inventedFigures
            guard !invented.isEmpty else { return nil }
            return "Check these figures in \(spec.name); they weren't in your answers: \(invented.joined(separator: ", "))."
        }
    }

    private func remember(_ goal: GoalInstance) async {
        guard await rememberGoals(), let episode = GoalEpisode.from(goal, nowMs: now()) else { return }
        try? await repository.saveEpisode(episode)
    }

    /// Runs one task of an in-progress stage through its capability and stores the drafts as new
    /// document versions. Drafts never change stage state; the user submits and approves.
    public func runTask(
        goalID: String, stageID: String, taskID: String
    ) async -> Result<(GoalWorkspace, notes: [String]), GoalCoordinatorError> {
        let loaded = await workspace(goalID: goalID)
        guard case let .success(ws) = loaded else { return loaded.map { ($0, []) } }
        guard ws.displayState(stageID) == .inProgress,
              let stage = ws.blueprint.stage(stageID), let task = stage.tasks.first(where: { $0.id == taskID }),
              let generation = ws.goal.stages[stageID]?.startedAtGeneration
        else { return .failure(.stageNotEditable(stageID)) }

        let request = GoalRequests.build(task: task, stage: stage, generation: generation, workspace: ws)
        let result = await router.run(request)
        guard case let .success(output) = result else {
            return .failure(.capability(result.failureValue ?? .failed))
        }
        // The goal may have moved while the adapter ran. Keep drafts only for a stage that is
        // still in progress from the same start (G3.4.2).
        let latest = await workspace(goalID: goalID)
        guard case let .success(current) = latest else { return latest.map { ($0, []) } }
        guard current.displayState(stageID) == .inProgress,
              current.goal.stages[stageID]?.startedAtGeneration == generation
        else { return .failure(.transition(.staleGeneration(expected: current.goal.stages[stageID]?.startedAtGeneration ?? -1,
                                                                got: generation))) }
        var documents = current.documents
        for (docID, sections) in output.drafts.sorted(by: { $0.key < $1.key }) where !sections.isEmpty {
            guard let spec = current.blueprint.document(docID) else { continue }
            let existing = documents[docID] ?? GoalDocument(goalID: goalID, specID: docID)
            switch DocumentVersioning.append(sections, to: existing, spec: spec, capability: task.capability,
                                             generation: generation, nowMs: now()) {
            case let .success(next): documents[docID] = next
            case .failure(.unchanged): continue
            case let .failure(error): return .failure(.version(error))
            }
        }
        let saved = await save(current.goal, blueprint: current.blueprint, documents: documents,
                               changed: Set(output.drafts.keys))
        let warnings = Self.figureWarnings(output, request: request, blueprint: current.blueprint)
        return saved.map { ($0, output.notes + warnings) }
    }

    /// The user edits a section (`text`) or confirms drafted sections (`text == nil`).
    public func editDocument(
        goalID: String, documentID: String, sectionIDs: Set<String>, text: String?
    ) async -> Result<GoalWorkspace, GoalCoordinatorError> {
        let loaded = await workspace(goalID: goalID)
        guard case let .success(ws) = loaded else { return loaded }
        guard let spec = ws.blueprint.document(documentID), let producer = ws.blueprint.producer(of: documentID),
              [.inProgress, .awaitingReview].contains(ws.displayState(producer.id))
        else { return .failure(.stageNotEditable(ws.blueprint.producer(of: documentID)?.id ?? documentID)) }
        let existing = ws.documents[documentID] ?? GoalDocument(goalID: goalID, specID: documentID)
        let generation = ws.goal.generation
        let result: Result<GoalDocument, DocumentVersioning.VersionError>
        if let text, let sectionID = sectionIDs.first, sectionIDs.count == 1 {
            result = DocumentVersioning.edit(sectionID, text: text, in: existing, spec: spec, generation: generation, nowMs: now())
        } else {
            result = DocumentVersioning.confirm(sectionIDs, in: existing, spec: spec, generation: generation, nowMs: now())
        }
        switch result {
        case let .failure(error): return .failure(.version(error))
        case let .success(document):
            var documents = ws.documents
            documents[documentID] = document
            return await save(ws.goal, blueprint: ws.blueprint, documents: documents, changed: [documentID])
        }
    }

    public func deleteGoal(id: String) async -> Result<Void, GoalCoordinatorError> {
        do {
            try await repository.deleteGoal(id: id)
            return .success(())
        } catch {
            return .failure(.storage)
        }
    }

    private func save(
        _ goal: GoalInstance, blueprint: GoalBlueprint, documents: [String: GoalDocument], changed: Set<String> = []
    ) async -> Result<GoalWorkspace, GoalCoordinatorError> {
        do {
            try await repository.saveGoal(goal)
            for id in changed.sorted() {
                if let document = documents[id], !document.versions.isEmpty { try await repository.saveDocument(document) }
            }
            return .success(GoalWorkspace(goal: goal, blueprint: blueprint, documents: documents))
        } catch {
            return .failure(.storage)
        }
    }
}

extension Result {
    var failureValue: Failure? {
        if case let .failure(error) = self { return error }
        return nil
    }
}

/// Builds capability requests from a workspace: only the inputs the task declares.
enum GoalRequests {
    static func build(
        task: GoalBlueprint.TaskSpec, stage: GoalBlueprint.Stage, generation: Int, workspace ws: GoalWorkspace
    ) -> CapabilityRequest {
        var answers: [CapabilityRequest.Answer] = []
        var sources: [CapabilityRequest.Source] = []
        for input in task.inputs {
            switch input {
            case let .answer(id):
                guard let value = ws.goal.answers[id], let text = value.text, let question = ws.blueprint.question(id)
                else { continue }
                answers.append(.init(questionID: id, prompt: question.prompt, text: text, provenance: value.provenance))
            case let .document(id):
                guard let spec = ws.blueprint.document(id), let version = ws.documents[id]?.latest else { continue }
                let parts = spec.sections.compactMap { s in version.section(s.id).map { (title: s.title, text: $0.text) } }
                sources.append(.init(documentID: id, name: spec.name, sections: parts))
            }
        }
        return CapabilityRequest(
            goalTitle: ws.goal.title, stageID: stage.id, stageName: stage.name, task: task, generation: generation,
            answers: answers, sources: sources, targets: stage.outputs.compactMap(ws.blueprint.document)
        )
    }
}
