import ButlerCore
import Foundation
import SwiftUI

/// Drives the Studio's Goals section (guided-goals G6). Thin: every rule lives in `GoalCoordinator`
/// and the pure core; this turns results into published state and user-facing messages.
@MainActor
public final class GoalsViewModel: ObservableObject {
    public static let enabledKey = "butler.goals.enabled"

    @Published public private(set) var goals: [GoalInstance] = []
    @Published public private(set) var workspace: GoalWorkspace?
    @Published public private(set) var runningTaskID: String?
    @Published public private(set) var notes: [String] = []
    /// Finished goals Butler may reuse answers from (empty without local-learning consent).
    @Published public private(set) var episodes: [GoalEpisode] = []
    @Published public var errorMessage: String?
    @Published public var infoMessage: String?
    @Published public var enabled: Bool {
        didSet { defaults.set(enabled, forKey: Self.enabledKey) }
    }

    public let blueprints: [GoalBlueprint]
    /// Records a folder the user picked in the export panel (the panel pick is the grant).
    public var grantFolder: (@Sendable (String) async -> Void)?
    /// Called after an audit event is recorded, so Activity can refresh.
    public var didRecordAudit: (@MainActor () async -> Void)?
    private let coordinator: GoalCoordinator
    private let exporter: GoalDocumentExporter
    private let recordAudit: @Sendable (_ type: String, _ summary: String) async -> Void
    private let defaults: UserDefaults

    public init(
        coordinator: GoalCoordinator, exporter: GoalDocumentExporter, defaults: UserDefaults = .standard,
        audit: @escaping @Sendable (_ type: String, _ summary: String) async -> Void = { _, _ in }
    ) {
        self.coordinator = coordinator
        self.exporter = exporter
        self.recordAudit = audit
        self.defaults = defaults
        self.blueprints = coordinator.blueprints
        self.enabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
    }

    /// Decisions waiting across every goal: the Goals badge.
    public var decisionCount: Int {
        goals.reduce(0) { total, goal in
            guard let bp = blueprint(for: goal) else { return total }
            return total + GoalProgress.pendingDecisions(goal, blueprint: bp).count
        }
    }

    /// The single quiet cue for the panel: the goal with the most decisions waiting, if any.
    public var nextDecisionCue: (goalID: String, text: String)? {
        let ranked = goals.compactMap { goal -> (GoalInstance, Int)? in
            guard let bp = blueprint(for: goal) else { return nil }
            let count = GoalProgress.pendingDecisions(goal, blueprint: bp).count
            return count > 0 ? (goal, count) : nil
        }.sorted { ($0.1, $0.0.updatedAtMs) > ($1.1, $1.0.updatedAtMs) }
        guard enabled, let (goal, count) = ranked.first else { return nil }
        return (goal.id, "\(goal.title) · \(count) decision\(count == 1 ? "" : "s") waiting")
    }

    private func audit(_ type: String, _ summary: String) async {
        await recordAudit(type, summary)
        await didRecordAudit?()
    }

    public func blueprint(for goal: GoalInstance) -> GoalBlueprint? {
        blueprints.first { $0.id == goal.blueprintID && $0.version == goal.blueprintVersion }
    }

    public func refresh() async {
        do {
            goals = try await coordinator.goals()
        } catch {
            errorMessage = GoalPresentation.message(for: .storage, blueprint: nil)
        }
    }

    public func start(blueprintID: String, title: String) async {
        handle(await coordinator.startGoal(blueprintID: blueprintID, title: title))
        if let ws = workspace { await audit("goal.started", "Started a goal from \(ws.blueprint.name)") }
        await refresh()
    }

    public func open(goalID: String) async {
        notes = []
        handle(await coordinator.workspace(goalID: goalID))
        episodes = workspace?.goal.phase == .discovery
            ? await coordinator.episodes().filter { $0.goalID != goalID } : []
    }

    /// Answers a long-text question from a file the user picked; recorded as "From your file".
    public func attachFile(questionID: String, url: URL, reader: GoalAttachmentReader = GoalAttachmentReader()) async {
        switch reader.read(url) {
        case let .success(text):
            await send(.answer(questionID: questionID, text: text, provenance: .userUpload))
        case let .failure(error):
            errorMessage = Self.attachmentMessage(error)
        }
    }

    static func attachmentMessage(_ error: GoalAttachmentReader.ReadError) -> String {
        switch error {
        case .unsupportedType: "Choose a plain text or Markdown file."
        case .notReadable: "Butler couldn't read that file."
        case .tooLarge: "That file is too long for one answer. Paste the relevant part instead."
        case .empty: "That file is empty."
        }
    }

    /// Copies confirmed answers from a finished goal as assumptions to confirm (G7.3).
    public func reuseAnswers(fromGoal episodeGoalID: String) async {
        guard let goalID = workspace?.goal.id else { return }
        handle(await coordinator.prefill(goalID: goalID, fromEpisode: episodeGoalID))
    }

    public func close() {
        workspace = nil
        notes = []
        errorMessage = nil
    }

    public func send(_ event: GoalEvent) async {
        guard let goalID = workspace?.goal.id else { return }
        let ok = handle(await coordinator.apply(event, goalID: goalID))
        if ok, let type = Self.auditType(event) { await audit(type, "Goal \(Self.eventSummary(event))") }
        await refresh()
    }

    public func run(stageID: String, taskID: String) async {
        guard let goalID = workspace?.goal.id, runningTaskID == nil else { return }
        runningTaskID = taskID
        defer { runningTaskID = nil }
        switch await coordinator.runTask(goalID: goalID, stageID: stageID, taskID: taskID) {
        case let .success((ws, notes)):
            workspace = ws
            self.notes = notes
            errorMessage = nil
        case let .failure(error):
            let message = GoalPresentation.message(for: error, blueprint: workspace?.blueprint)
            await open(goalID: goalID) // the goal may have moved while the task ran
            errorMessage = message
        }
    }

    public func editSection(documentID: String, sectionID: String, text: String) async {
        guard let goalID = workspace?.goal.id else { return }
        handle(await coordinator.editDocument(goalID: goalID, documentID: documentID, sectionIDs: [sectionID], text: text))
    }

    public func confirm(documentID: String, sectionIDs: Set<String>) async {
        guard let goalID = workspace?.goal.id else { return }
        handle(await coordinator.editDocument(goalID: goalID, documentID: documentID, sectionIDs: sectionIDs, text: nil))
    }

    /// Writes the document after the user approved the export preview. Returns the file path.
    @discardableResult
    public func export(documentID: String, folder: String, pickedByUser: Bool = false) async -> String? {
        if pickedByUser { await grantFolder?(folder) }
        guard let ws = workspace, let spec = ws.blueprint.document(documentID),
              let version = ws.documents[documentID]?.latest?.number else { return nil }
        let markdown = DocumentExport.markdown(documentID: documentID, documents: ws.documents,
                                               goal: ws.goal, blueprint: ws.blueprint)
        let name = GoalDocumentExporter.fileName(goalTitle: ws.goal.title, documentName: spec.name)
        switch await exporter.export(markdown: markdown, goalID: ws.goal.id, documentID: documentID,
                                     version: version, fileName: name, folder: folder) {
        case let .success(receipt):
            infoMessage = receipt.alreadyExported ? "Already exported as \(name)." : "Exported \(name)."
            if !receipt.alreadyExported { await audit("goal.document_exported", "Exported \(spec.name) v\(version)") }
            return receipt.path
        case let .failure(error):
            errorMessage = Self.exportMessage(error)
            return nil
        }
    }

    public func delete(goalID: String) async {
        if case .failure = await coordinator.deleteGoal(id: goalID) {
            errorMessage = GoalPresentation.message(for: .storage, blueprint: nil)
        } else {
            if workspace?.goal.id == goalID { close() }
            await audit("goal.deleted", "Deleted a goal and its documents")
        }
        await refresh()
    }

    public func deleteAll() async {
        for goal in goals { _ = await coordinator.deleteGoal(id: goal.id) }
        close()
        await audit("goal.deleted_all", "Deleted all goal data")
        await refresh()
    }

    @discardableResult
    private func handle(_ result: Result<GoalWorkspace, GoalCoordinatorError>) -> Bool {
        switch result {
        case let .success(ws):
            workspace = ws
            errorMessage = nil
            return true
        case let .failure(error):
            errorMessage = GoalPresentation.message(for: error, blueprint: workspace?.blueprint)
            return false
        }
    }

    static func exportMessage(_ error: GoalDocumentExporter.ExportError) -> String {
        switch error {
        case .nothingToExport: "Draft the document before exporting it."
        case .notAuthorized: "Choose a folder you've allowed Butler to write to."
        case .fileExists: "A different file with that name already exists. Butler won't overwrite it."
        case .writeFailed: "Butler couldn't write the file."
        }
    }

    /// Audit event types: shape only, never answers or document text.
    static func auditType(_ event: GoalEvent) -> String? {
        switch event {
        case .approvePlan: "goal.plan_approved"
        case .approveStage: "goal.stage_approved"
        case .reopenStage: "goal.stage_reopened"
        case .removeStage, .restoreStage: "goal.plan_edited"
        default: nil
        }
    }

    static func eventSummary(_ event: GoalEvent) -> String {
        switch event {
        case .approvePlan: "plan approved"
        case let .approveStage(id, _): "stage \(id) approved"
        case let .reopenStage(id): "stage \(id) reopened"
        case let .removeStage(id): "stage \(id) removed from plan"
        case let .restoreStage(id): "stage \(id) restored to plan"
        default: "updated"
        }
    }
}
