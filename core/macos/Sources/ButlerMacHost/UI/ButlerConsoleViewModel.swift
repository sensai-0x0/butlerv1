import AppKit
import ButlerCore
import ButlerIntelligenceHost
import Combine
import Foundation
import SwiftUI

@MainActor
public final class ButlerConsoleViewModel: ObservableObject {
    public enum ConsoleTab: String, CaseIterable, Identifiable {
        case capture = "Capture Bar"
        case proposal = "Workflow Proposal"
        case review = "Review Console"
        case library = "Projects & Library"
        case audit = "Audit & Permissions"
        public var id: String { rawValue }
    }

    @Published public var selectedTab: ConsoleTab = .capture
    /// Live activity mirrored from Chrome over `activity_sync`. Never persisted.
    @Published public var chromeActivity: ActivitySyncPayload?
    @Published public var chromeConnected: Bool = false
    @Published public var rawNoteText: String = """
    Client call — December 1

    We agreed to use a phased rollout for onboarding.
    Ana owns the rollout plan.
    The vendor API access is still pending.
    Next milestone is December 15.
    We need to update the project tracker and schedule a follow-up.
    """
    @Published public var sourceRef: String = "fixture://Client-call-Dec-1.md"
    @Published public var planSteps: [PlanStep] = WorkflowPlanner.makeMeetingNoteToProjectUpdatePlan(sourceRef: "fixture://Client-call-Dec-1.md")
    @Published public var extraction: StructuredMeetingExtraction?
    @Published public var draftUpdate: String = ""
    @Published public var draftCritique: [String] = []
    @Published public var fieldDiffs: [FieldDiff] = []
    @Published public var proposedRecord: ProjectsRecord?
    @Published public var originalFieldValues: [String: String] = [:]
    @Published public var projectRecords: [ProjectsRecord] = []
    @Published public var savedWorkflows: [Workflow] = []
    /// Active Reflection editor state: the draft being shaped, its validated preview, and the
    /// Chrome recordings it can import. Saving stays in this app's encrypted store (ADR-0011).
    @Published public var reflection = ActiveReflectionDraft()
    @Published public var reflectionPreview: Workflow?
    @Published public var availableChromeDrafts: [WorkflowDraft] = []
    @Published public var auditEvents: [AuditEvent] = []
    @Published public var authorizedFolders: [String] = []
    @Published public var butlerEnabled: Bool = true
    @Published public var learningEnabled: Bool = false
    @Published public var consentGeneration: Int = 0
    @Published public var hasGeminiCredential: Bool = false
    @Published public var geminiInput: String = ""
    @Published public var cloudInferenceEnabled: Bool = false
    @Published public var cloudConsentGeneration: Int = 0
    @Published public var hasAnthropicCredential: Bool = false
    @Published public var anthropicKeyInput: String = ""
    @Published public var cloudFastProvider: String = "anthropic"
    /// The app's intelligence runtime. Consent and key changes reconcile it; when it is ready,
    /// LLM features route through it (complexity-based model selection).
    /// The Supervisor (S4): follows cloud consent like the runtime does.
    public var supervisor: SupervisorController?

    public var intelligenceRuntime: IntelligenceRuntimeController? {
        didSet { cloudFastProvider = intelligenceRuntime?.fastProvider ?? cloudFastProvider }
    }
    @Published public var chromeExtensionID: String = ""
    @Published public var nativeMessagingStatus: String = "Chrome connection not checked yet"
    @Published public var bridgeListening: Bool = false
    @Published public var bridgeSocketPath: String = ""
    @Published public var activeCandidate: Candidate?
    @Published public var statusBanner: String = "Ready — 0 unapproved writes"

    public let controller: Controller
    public let registry: ToolRegistry
    public let store: EncryptedStore
    public let keychain: KeychainService
    public let environment: AppEnvironment
    public let providerCredentials: any ProviderCredentialStore
    public let notesConnector: LocalMarkdownNotesConnector
    public let projectsDB: LocalProjectsDatabaseConnector
    public let bridgeServer: BridgeServerActor?
    /// Guided Goals (ADR-0008..0010): its own view model over the same encrypted store.
    public let goals: GoalsViewModel
    /// Lets other surfaces (the panel's goal cue) ask the Studio to show a section.
    @Published var studioSectionRequest: StudioSection?
    private var goalsChanges: AnyCancellable?
    private let mockLLM = MockLLMClient()
    private let geminiLLM: GeminiLLMClient
    let clock = SystemClock()
    private var activeTask: TaskEnvelope?

    public init(
        controller: Controller,
        registry: ToolRegistry = ToolRegistry(),
        store: EncryptedStore,
        keychain: KeychainService,
        environment: AppEnvironment = .production,
        providerCredentials: (any ProviderCredentialStore)? = nil,
        notesConnector: LocalMarkdownNotesConnector,
        projectsDB: LocalProjectsDatabaseConnector,
        bridgeServer: BridgeServerActor? = nil
    ) {
        let providerCredentials = providerCredentials ?? keychain
        self.controller = controller
        self.registry = registry
        self.store = store
        self.keychain = keychain
        self.environment = environment
        self.providerCredentials = providerCredentials
        self.notesConnector = notesConnector
        self.projectsDB = projectsDB
        self.bridgeServer = bridgeServer
        self.geminiLLM = GeminiLLMClient(credentials: providerCredentials)
        self.goals = Self.makeGoals(store: store, notesConnector: notesConnector, keychain: keychain)
        // The Studio sidebar badge reads goal state, so goal changes redraw the console.
        self.goalsChanges = goals.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    private static func makeGoals(
        store: EncryptedStore, notesConnector: LocalMarkdownNotesConnector, keychain: KeychainService
    ) -> GoalsViewModel {
        let model = OnDeviceGoalModel()
        let router = CapabilityRouter(adapters: [
            ModelDraftAdapter(capability: .draftSection, model: model),
            ModelDraftAdapter(capability: .summariseSources, model: model),
            TemplateFillAdapter(), ChecklistAdapter(), ReconcileAdapter()
        ])
        let coordinator = GoalCoordinator(
            repository: store, registry: BlueprintRegistry(source: BundleBlueprintSource()), router: router,
            now: { Int64(Date().timeIntervalSince1970 * 1000) },
            // Finished goals are remembered only under the existing local-learning consent (ADR-0010).
            rememberGoals: { await keychain.isLearningEnabled() }
        )
        let grants = ExportFolderGrants()
        let exporter = GoalDocumentExporter(authorizedFolders: {
            await grants.list() + notesConnector.listAuthorizedFolders()
        })
        let clock = SystemClock()
        let goals = GoalsViewModel(coordinator: coordinator, exporter: exporter) { type, summary in
            try? await store.appendAuditEvent(AuditEvent(
                eventID: UUID().uuidString, timestamp: clock.iso8601Now(),
                eventType: type, actor: "user", summary: summary
            ))
        }
        goals.grantFolder = { folder in await grants.grant(folder) }
        return goals
    }

    public func bootstrap() async {
        try? await projectsDB.seedCanonicalFixtureIfEmpty(nowISO: clock.iso8601Now())
        butlerEnabled = await controller.enabled
        learningEnabled = await keychain.isLearningEnabled()
        consentGeneration = await keychain.currentConsentGeneration()
        hasGeminiCredential = await providerCredentials.hasProviderSecret(provider: "gemini")
        await refreshCloudInferenceState()
        authorizedFolders = await notesConnector.listAuthorizedFolders()
        if let bridgeServer {
            bridgeListening = await bridgeServer.isListening
            bridgeSocketPath = await bridgeServer.socketPath
        }
        await syncNativeMessagingHosts()
        await refreshPersistedViews()
        goals.didRecordAudit = { [weak self] in await self?.refreshPersistedViews() }
        await goals.refresh()
    }

    func refreshPersistedViews() async {
        projectRecords = (try? await store.listProjectRecords()) ?? []
        savedWorkflows = (try? await store.listWorkflows()) ?? []
        auditEvents = (try? await store.listAuditEvents()) ?? []
    }

    public func ingestChromeContext(noteText: String, sourceRef: String, candidate: Candidate) async {
        if !noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rawNoteText = noteText
        }
        self.sourceRef = sourceRef
        self.activeCandidate = candidate
        self.planSteps = WorkflowPlanner.makeMeetingNoteToProjectUpdatePlan(sourceRef: sourceRef)
        self.statusBanner = "Butler · 1 ready from Chrome (\(candidate.evidence.reason))"
    }

    public func clearActiveCandidate() async {
        activeCandidate = nil
        if butlerEnabled {
            statusBanner = "Ready — 0 unapproved writes"
        }
    }

    public func syncConsentFromBridge(enabled: Bool, learningEnabled: Bool) async {
        let wasLearning = self.learningEnabled
        butlerEnabled = enabled
        self.learningEnabled = learningEnabled
        consentGeneration = await keychain.currentConsentGeneration()
        if !enabled {
            activeCandidate = nil
            statusBanner = "Butler paused"
        }
        // Learning turned off in Chrome must forget on the Mac too, exactly as the Mac toggle does.
        if wasLearning && !learningEnabled {
            await purgeInferredHistory(reason: "User disabled learning in Chrome")
            await bridgeServer?.broadcastConsent()
        }
    }

    /// Deletes learned habits and corrections and records that it happened.
    func purgeInferredHistory(reason: String) async {
        do {
            try await store.purgeAllInferredHistory()
        } catch {
            statusBanner = "Couldn’t forget learned habits. Turn learning off again to retry."
            return
        }
        try? await store.appendAuditEvent(AuditEvent(
            eventID: UUID().uuidString,
            timestamp: clock.iso8601Now(),
            eventType: "consent.learning_disabled",
            actor: "user",
            summary: "\(reason) and purged inferred history (consentGeneration=\(consentGeneration))"
        ))
        await refreshPersistedViews()
    }

    public func setButlerEnabled(_ enabled: Bool) async {
        await controller.setEnabled(enabled)
        butlerEnabled = enabled
        // Tell every connected browser at once, so none keeps learning on stale consent.
        await bridgeServer?.broadcastConsent()
        if !enabled {
            activeCandidate = nil
            statusBanner = "Butler paused — 0 active cues"
        } else {
            statusBanner = "Ready — 0 unapproved writes"
        }
        try? await store.appendAuditEvent(AuditEvent(
            eventID: UUID().uuidString,
            timestamp: clock.iso8601Now(),
            eventType: enabled ? "butler.resumed" : "butler.paused",
            actor: "user",
            summary: enabled ? "User resumed Butler" : "User paused Butler (kill switch)"
        ))
        await refreshPersistedViews()
    }

    public func setLearningOptIn(_ enabled: Bool) async {
        do {
            consentGeneration = try await keychain.setLearningEnabled(enabled)
            learningEnabled = enabled
            // Tell every connected browser at once, so none keeps learning on stale consent.
            await bridgeServer?.broadcastConsent()
            if !enabled {
                try? await store.purgeAllInferredHistory()
            }
            try? await store.appendAuditEvent(AuditEvent(
                eventID: UUID().uuidString,
                timestamp: clock.iso8601Now(),
                eventType: enabled ? "consent.learning_enabled" : "consent.learning_disabled",
                actor: "user",
                summary: enabled
                    ? "User opted into local learning (consentGeneration=\(consentGeneration))"
                    : "User disabled learning and purged inferred history (consentGeneration=\(consentGeneration))"
            ))
            await refreshPersistedViews()
        } catch {
            statusBanner = "Failed to update learning consent: \(error.localizedDescription)"
        }
    }

    public func pickNotesFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Authorize Notes Folder"
        if panel.runModal() == .OK, let url = panel.url {
            Task {
                var current = await notesConnector.listAuthorizedFolders()
                if !current.contains(url.path) {
                    current.append(url.path)
                    await notesConnector.setAuthorizedFolders(current)
                }
                authorizedFolders = current
                try? await store.appendAuditEvent(AuditEvent(
                    eventID: UUID().uuidString,
                    timestamp: clock.iso8601Now(),
                    eventType: "permission.notes_folder_authorized",
                    actor: "user",
                    summary: "User authorized a local Notes folder"
                ))
                await refreshPersistedViews()
            }
        }
    }

    public func loadNoteFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            Task {
                do {
                    let contents = try await notesConnector.readNote(at: url.path)
                    rawNoteText = contents
                    sourceRef = url.absoluteString
                    planSteps = WorkflowPlanner.makeMeetingNoteToProjectUpdatePlan(sourceRef: url.lastPathComponent)
                    statusBanner = "Loaded local note: \(url.lastPathComponent)"
                } catch {
                    statusBanner = "Rejected path outside authorized Notes folders."
                }
            }
        }
    }

    public func preparePlan() async {
        let task = TaskEnvelope(
            taskID: "task_\(UUID().uuidString.prefix(8))",
            intent: "Meeting note to project update",
            origin: TaskOrigin(surface: .macos, app: "Butler", documentID: sourceRef),
            inputs: [TaskInput(inputID: "in_1", type: .text, source: sourceRef, contentRef: sourceRef)],
            plan: planSteps,
            status: .draft
        )
        activeTask = task
        try? await store.saveTask(task)
        try? await store.appendAuditEvent(AuditEvent(
            eventID: UUID().uuidString,
            timestamp: clock.iso8601Now(),
            eventType: "plan.created",
            summary: "Prepared \(planSteps.count)-step DAG plan for \(task.intent)"
        ))
        await refreshPersistedViews()
        selectedTab = .proposal
    }

    public func runReadStepsAndBuildDiff() async {
        do {
            _ = try WorkflowPlanner.validateDAG(planSteps, registry: registry)
            let taskID = activeTask?.taskID ?? "task_\(UUID().uuidString.prefix(8))"
            let runID = "run_\(UUID().uuidString.prefix(8))"
            var completed = Set<String>()
            var preconditions: Set<String> = ["context_consent_granted", "database_connector_ready"]

            // Gate Step 1 (if present): notes.read_note
            if let readStep = planSteps.first(where: { $0.tool == "notes.read_note" }) {
                _ = try await registry.evaluatePreCallGate(
                    step: readStep,
                    runID: runID,
                    taskID: taskID,
                    targetRecord: "note",
                    arguments: ["note_path": .string(sourceRef)],
                    completedStepIDs: completed,
                    satisfiedPreconditions: preconditions,
                    approvalStatus: .notRequired,
                    clock: clock,
                    store: store
                )
                completed.insert(readStep.stepID)
            }

            // Gate Step 2: llm.extract_structured_data
            if let extractStep = planSteps.first(where: { $0.tool == "llm.extract_structured_data" }) {
                _ = try await registry.evaluatePreCallGate(
                    step: extractStep,
                    runID: runID,
                    taskID: taskID,
                    targetRecord: "extraction",
                    arguments: ["note_text": .string(rawNoteText), "source_id": .string(sourceRef)],
                    completedStepIDs: completed,
                    satisfiedPreconditions: preconditions,
                    approvalStatus: .notRequired,
                    clock: clock,
                    store: store
                )
                completed.insert(extractStep.stepID)
            }

            let client: LLMClientPort = intelligenceRuntime?.llmClient ?? (hasGeminiCredential ? geminiLLM : mockLLM)
            let extracted = try await client.extractStructuredFacts(noteText: rawNoteText, sourceID: sourceRef)
            let draft = try await client.draftProjectUpdate(extraction: extracted, templateHint: nil)
            let critique = try await client.critiqueDraft(draft: draft, extraction: extracted)

            // Gate Step 3: database.describe_schema
            if let schemaStep = planSteps.first(where: { $0.tool == "database.describe_schema" }) {
                _ = try await registry.evaluatePreCallGate(
                    step: schemaStep,
                    runID: runID,
                    taskID: taskID,
                    targetRecord: "Projects",
                    arguments: ["database_name": .string("Projects")],
                    completedStepIDs: completed,
                    satisfiedPreconditions: preconditions,
                    approvalStatus: .notRequired,
                    clock: clock,
                    store: store
                )
                completed.insert(schemaStep.stepID)
            }

            let schema = try await projectsDB.describeSchema()
            preconditions.insert("schema_inspected")
            let matches = try await projectsDB.queryRecords(matchingProject: extracted.projectName)
            let diffTuple = try WorkflowPlanner.buildFieldDiff(
                extraction: extracted,
                sourceNoteRef: sourceRef,
                existingRecord: matches.first,
                liveSchema: schema,
                timestampISO: clock.iso8601Now()
            )

            extraction = extracted
            draftUpdate = draft
            draftCritique = critique
            proposedRecord = diffTuple.proposedRecord
            fieldDiffs = diffTuple.diffs
            originalFieldValues = Dictionary(uniqueKeysWithValues: diffTuple.diffs.map { ($0.field, $0.proposedValue) })

            if var task = activeTask {
                task.status = .awaitingApproval
                activeTask = task
                try? await store.saveTask(task)
            }

            statusBanner = "Schema verified · Awaiting explicit approval"
            try? await store.appendAuditEvent(AuditEvent(
                eventID: UUID().uuidString,
                timestamp: clock.iso8601Now(),
                eventType: "review.diff_ready",
                summary: "Generated grounded extraction & Projects diff for \(extracted.projectName)"
            ))
            await refreshPersistedViews()
            selectedTab = .review
        } catch {
            statusBanner = "Blocked: \(error.localizedDescription)"
        }
    }

    public func approveAndCommitWrite() async {
        guard var record = proposedRecord else { return }
        for diff in fieldDiffs {
            switch diff.field {
            case "Project": record.project = diff.proposedValue
            case "Status": record.status = diff.proposedValue
            case "Owner": record.owner = diff.proposedValue.isEmpty ? nil : diff.proposedValue
            case "Due date": record.dueDate = diff.proposedValue.isEmpty ? nil : diff.proposedValue
            case "Decisions": record.decisions = diff.proposedValue.isEmpty ? nil : diff.proposedValue
            case "Risks": record.risks = diff.proposedValue.isEmpty ? nil : diff.proposedValue
            case "Action items":
                let items = diff.proposedValue.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                record.actionItems = items.isEmpty ? nil : items
            case "Source note": record.sourceNote = diff.proposedValue
            default: break
            }
        }

        let taskID = activeTask?.taskID ?? "task_manual"
        let runID = "run_\(UUID().uuidString.prefix(8))"
        let isCreate = record.recordID == nil
        let targetID = record.recordID ?? "proj_q3_onboarding"
        let opName = isCreate ? "database.create_page" : "database.update_page_properties"
        let idempotencyKey = ToolRegistry.makeIdempotencyKey(taskID: taskID, targetRecord: targetID, operation: opName)

        do {
            let writeStep = PlanStep(
                stepID: "step_5_write_project",
                tool: opName,
                purpose: "Write approved Projects record",
                riskLevel: .highRiskWrite,
                approvalRequired: true
            )
            var writeArgs: [String: JSONValue] = [
                "Project": .string(record.project),
                "Status": .string(record.status),
                "Source note": .string(record.sourceNote),
                "Last updated": .string(record.lastUpdated)
            ]
            if !isCreate {
                writeArgs["record_id"] = .string(targetID)
            }

            let decision = try await registry.evaluatePreCallGate(
                step: writeStep,
                runID: runID,
                taskID: taskID,
                targetRecord: targetID,
                arguments: writeArgs,
                completedStepIDs: [],
                satisfiedPreconditions: ["schema_inspected", "user_diff_approved"],
                approvalStatus: .approved,
                clock: clock,
                store: store
            )

            if let dedup = decision.deduplicatedResult {
                statusBanner = "Deduplicated idempotent write (\(idempotencyKey)) · \(dedup.count) fields"
                return
            }

            _ = try await projectsDB.describeSchema()
            if !isCreate {
                let res = try await projectsDB.updatePageProperties(recordID: targetID, record: record, idempotencyKey: idempotencyKey)
                proposedRecord = res.updated
            } else {
                proposedRecord = try await projectsDB.createPage(record, idempotencyKey: idempotencyKey)
            }

            // Record completed ToolCall with result for future idempotency deduplication
            var completedCall = decision.intendedCall
            completedCall.result = ["status": .string("committed"), "record_id": .string(targetID)]
            completedCall.completedAt = clock.iso8601Now()
            try? await store.appendToolCall(completedCall)

            // Capture opt-in LearningSignals ONLY when learning is explicitly enabled
            var signals: [LearningSignal] = []
            if learningEnabled {
                for diff in fieldDiffs {
                    let initial = originalFieldValues[diff.field] ?? diff.proposedValue
                    if initial != diff.proposedValue {
                        let sig = LearningSignal(
                            signalID: UUID().uuidString,
                            runID: runID,
                            workflowID: activeTask?.workflowID,
                            stepID: "step_5_write_project",
                            field: diff.field,
                            modelOutput: initial,
                            userCorrection: diff.proposedValue,
                            correctionType: .edit,
                            lesson: "User edited \(diff.field) before approval",
                            createdAt: clock.iso8601Now()
                        )
                        signals.append(sig)
                        try? await store.appendLearningSignal(sig)
                    }
                }
            }

            let run = WorkflowRun(
                runID: runID,
                taskID: taskID,
                workflowID: activeTask?.workflowID,
                startedAt: clock.iso8601Now(),
                completedAt: clock.iso8601Now(),
                status: .completed,
                plan: planSteps,
                toolCalls: [completedCall],
                userEdits: signals,
                outcome: ["record_id": .string(targetID)]
            )
            try? await store.saveRun(run)

            if var task = activeTask {
                task.status = .completed
                activeTask = task
                try? await store.saveTask(task)
            }

            statusBanner = "Approved & committed idempotently (\(idempotencyKey))"
            try? await store.appendAuditEvent(AuditEvent(
                eventID: UUID().uuidString,
                timestamp: clock.iso8601Now(),
                eventType: "approval.approved",
                actor: "user",
                summary: "Approved Projects DB write for \(record.project) with rollback snapshot"
            ))
            await refreshPersistedViews()
        } catch {
            statusBanner = "Write failed safely: \(error.localizedDescription)"
        }
    }

    public func rejectWrite() async {
        statusBanner = "Rejected — 0 writes committed"
        if var task = activeTask {
            task.status = .cancelled
            activeTask = task
            try? await store.saveTask(task)
        }
        try? await store.appendAuditEvent(AuditEvent(
            eventID: UUID().uuidString,
            timestamp: clock.iso8601Now(),
            eventType: "approval.rejected",
            actor: "user",
            summary: "Rejected proposed Projects DB write"
        ))
        await refreshPersistedViews()
    }

    public func rollbackProjectRecord(id: String) async {
        do {
            if let restored = try await projectsDB.rollbackLatestWrite(recordID: id) {
                proposedRecord = restored
                statusBanner = "Rolled back \(restored.project) to pre-write snapshot"
                try? await store.appendAuditEvent(AuditEvent(
                    eventID: UUID().uuidString,
                    timestamp: clock.iso8601Now(),
                    eventType: "database.rollback",
                    actor: "user",
                    summary: "Rolled back Projects record \(id) to pre-write snapshot"
                ))
                await refreshPersistedViews()
            } else {
                statusBanner = "No rollback snapshot available for \(id)"
            }
        } catch {
            statusBanner = "Rollback failed: \(error.localizedDescription)"
        }
    }

    public func saveCurrentAsWorkflow() async {
        let wf = Workflow(
            workflowID: "wf_meeting_note_to_project",
            name: "Meeting note to project update",
            trigger: "Explicit capture of meeting note",
            steps: planSteps,
            requiredPermissions: ["notes.read", "llm.invoke", "database.read", "database.write"],
            confidence: 1.0,
            usageCount: 1,
            createdFrom: .userSaved,
            version: 1
        )
        try? await store.saveWorkflow(wf)
        try? await store.appendAuditEvent(AuditEvent(
            eventID: UUID().uuidString,
            timestamp: clock.iso8601Now(),
            eventType: "workflow.saved",
            actor: "user",
            summary: "Saved user-confirmed workflow '\(wf.name)'"
        ))
        statusBanner = "Saved workflow '\(wf.name)'"
        await refreshPersistedViews()
    }

    public func deleteSavedWorkflow(id: String) async {
        try? await store.deleteWorkflow(id: id)
        try? await store.appendAuditEvent(AuditEvent(
            eventID: UUID().uuidString,
            timestamp: clock.iso8601Now(),
            eventType: "workflow.deleted",
            actor: "user",
            summary: "Forgot saved workflow \(id)"
        ))
        await refreshPersistedViews()
    }

    public func saveGeminiCredential() async {
        guard environment != .development else {
            geminiInput = ""
            statusBanner = "Development credentials are loaded from .env"
            return
        }
        let trimmed = geminiInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try? await keychain.saveGeminiSecret(trimmed)
        geminiInput = ""
        hasGeminiCredential = true
        statusBanner = "Gemini credential saved in macOS Keychain (non-synced)"
        await intelligenceRuntime?.refresh()
    }

    public func forgetAllHistory() async {
        consentGeneration = (try? await keychain.incrementConsentGenerationAndPurge()) ?? consentGeneration + 1
        learningEnabled = false
        // Tell every connected browser at once, so none keeps learning on stale consent.
        await bridgeServer?.broadcastConsent()
        try? await store.purgeAllInferredHistory()
        try? await store.appendAuditEvent(AuditEvent(
            eventID: UUID().uuidString,
            timestamp: clock.iso8601Now(),
            eventType: "consent.purged",
            actor: "user",
            summary: "Purged inferred history and incremented consentGeneration to \(consentGeneration)"
        ))
        await refreshPersistedViews()
    }
}
