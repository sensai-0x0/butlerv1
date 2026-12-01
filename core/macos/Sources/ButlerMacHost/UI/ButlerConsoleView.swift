import AppKit
import ButlerCore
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
    @Published public var auditEvents: [AuditEvent] = []
    @Published public var authorizedFolders: [String] = []
    @Published public var butlerEnabled: Bool = true
    @Published public var learningEnabled: Bool = false
    @Published public var consentGeneration: Int = 0
    @Published public var hasGeminiCredential: Bool = false
    @Published public var geminiInput: String = ""
    @Published public var chromeExtensionID: String = ""
    @Published public var bridgeListening: Bool = false
    @Published public var bridgeSocketPath: String = ""
    @Published public var activeCandidate: Candidate?
    @Published public var statusBanner: String = "Ready — 0 unapproved writes"

    public let controller: Controller
    public let registry: ToolRegistry
    public let store: EncryptedStore
    public let keychain: KeychainService
    public let notesConnector: LocalMarkdownNotesConnector
    public let projectsDB: LocalProjectsDatabaseConnector
    public let bridgeServer: BridgeServerActor?
    private let mockLLM = MockLLMClient()
    private let geminiLLM: GeminiLLMClient
    private let clock = SystemClock()
    private var activeTask: TaskEnvelope?

    public init(
        controller: Controller,
        registry: ToolRegistry = ToolRegistry(),
        store: EncryptedStore,
        keychain: KeychainService,
        notesConnector: LocalMarkdownNotesConnector,
        projectsDB: LocalProjectsDatabaseConnector,
        bridgeServer: BridgeServerActor? = nil
    ) {
        self.controller = controller
        self.registry = registry
        self.store = store
        self.keychain = keychain
        self.notesConnector = notesConnector
        self.projectsDB = projectsDB
        self.bridgeServer = bridgeServer
        self.geminiLLM = GeminiLLMClient(keychain: keychain)
    }

    public func bootstrap() async {
        try? await projectsDB.seedCanonicalFixtureIfEmpty(nowISO: clock.iso8601Now())
        butlerEnabled = await controller.enabled
        learningEnabled = await keychain.isLearningEnabled()
        consentGeneration = await keychain.currentConsentGeneration()
        hasGeminiCredential = ((try? await keychain.loadGeminiSecret())?.isEmpty == false)
        authorizedFolders = await notesConnector.listAuthorizedFolders()
        if let bridgeServer {
            bridgeListening = await bridgeServer.isListening
            bridgeSocketPath = await bridgeServer.socketPath
        }
        await refreshPersistedViews()
    }

    private func refreshPersistedViews() async {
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
        butlerEnabled = enabled
        self.learningEnabled = learningEnabled
        consentGeneration = await keychain.currentConsentGeneration()
        if !enabled {
            activeCandidate = nil
            statusBanner = "Butler paused"
        }
    }

    public func setButlerEnabled(_ enabled: Bool) async {
        await controller.setEnabled(enabled)
        butlerEnabled = enabled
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

            let client: LLMClientPort = hasGeminiCredential ? geminiLLM : mockLLM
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

    public func installNativeMessagingManifest() async {
        guard let helperPath = BridgeServerActor.resolveBundledHelperPath() else {
            statusBanner = "Helper binary not bundled here; build Butler.app or release binary first."
            return
        }
        let trimmed = chromeExtensionID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            statusBanner = "Enter Chrome extension ID before installing Native Messaging manifest."
            return
        }
        let origin = trimmed.hasPrefix("chrome-extension://") ? trimmed : "chrome-extension://\(trimmed)/"
        do {
            let url = try BridgeServerActor.installNativeMessagingManifest(helperPath: helperPath, allowedOrigins: [origin])
            statusBanner = "Installed Native Messaging manifest at \(url.lastPathComponent)"
            try? await store.appendAuditEvent(AuditEvent(
                eventID: UUID().uuidString,
                timestamp: clock.iso8601Now(),
                eventType: "bridge.manifest_installed",
                actor: "user",
                summary: "Installed Chrome Native Messaging manifest"
            ))
            await refreshPersistedViews()
        } catch {
            statusBanner = "Manifest install failed: \(error.localizedDescription)"
        }
    }

    public func saveGeminiCredential() async {
        let trimmed = geminiInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try? await keychain.saveGeminiSecret(trimmed)
        geminiInput = ""
        hasGeminiCredential = true
        statusBanner = "Gemini credential saved in macOS Keychain (non-synced)"
    }

    public func forgetAllHistory() async {
        consentGeneration = (try? await keychain.incrementConsentGenerationAndPurge()) ?? consentGeneration + 1
        learningEnabled = false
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

public struct ButlerConsoleView: View {
    @ObservedObject public var viewModel: ButlerConsoleViewModel

    public init(viewModel: ButlerConsoleViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                if let logo = BrandAssets.logo() {
                    Image(nsImage: logo)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 22, height: 22)
                        .accessibilityHidden(true)
                }
                Text("Butler · Workflow Mirror")
                    .font(.headline)
                if viewModel.activeCandidate != nil {
                    Text("Butler · 1")
                        .font(.caption.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.15))
                        .clipShape(Capsule())
                }
                Spacer()
                Text(viewModel.statusBanner)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(12)

            Picker("Screen", selection: $viewModel.selectedTab) {
                ForEach(ButlerConsoleViewModel.ConsoleTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)

            Divider()

            Group {
                switch viewModel.selectedTab {
                case .capture: captureView
                case .proposal: proposalView
                case .review: reviewView
                case .library: libraryView
                case .audit: auditView
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var captureView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Meeting Note Input (\(viewModel.sourceRef))")
                    .font(.subheadline.bold())
                Spacer()
                Button("Authorize Notes Folder") { viewModel.pickNotesFolder() }
                Button("Open Note…") { viewModel.loadNoteFile() }
            }
            TextEditor(text: $viewModel.rawNoteText)
                .font(.system(.body, design: .monospaced))
                .border(Color.secondary.opacity(0.3))
            HStack {
                Text("Matched Workflow: Meeting note -> Project update")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Propose DAG Plan ->") {
                    Task { await viewModel.preparePlan() }
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private var proposalView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Proposed DAG Plan (\(viewModel.planSteps.count) steps)")
                    .font(.subheadline.bold())
                Spacer()
                Button("Save Workflow") {
                    Task { await viewModel.saveCurrentAsWorkflow() }
                }
                Button("Run Read Steps & Preview Diff ->") {
                    Task { await viewModel.runReadStepsAndBuildDiff() }
                }
                .buttonStyle(.borderedProminent)
            }
            List {
                ForEach(viewModel.planSteps) { step in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(step.tool).font(.system(.body, design: .monospaced).bold())
                            Spacer()
                            Text(step.riskLevel.rawValue).font(.caption)
                        }
                        Text(step.purpose).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .onMove { from, to in
                    viewModel.planSteps.move(fromOffsets: from, toOffset: to)
                }
                .onDelete { offsets in
                    viewModel.planSteps.remove(atOffsets: offsets)
                }
            }
        }
    }

    private var reviewView: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Source Citations (100% Traceable)")
                    .font(.subheadline.bold())
                if let extraction = viewModel.extraction {
                    List(extraction.decisions + extraction.risks + extraction.actionItems) { fact in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(fact.category.uppercased()): \(fact.value)").font(.caption.bold())
                            Text("L\(fact.sourceSpan.lineNumber): \"\(fact.sourceSpan.quotedText)\"")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Text("Run read steps from Workflow Proposal first.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: 320)

            VStack(alignment: .leading, spacing: 8) {
                Text("Draft Project Update")
                    .font(.subheadline.bold())
                TextEditor(text: $viewModel.draftUpdate)
                    .frame(height: 74)
                    .border(Color.secondary.opacity(0.3))

                if !viewModel.draftCritique.isEmpty {
                    Text("Critique: \(viewModel.draftCritique.joined(separator: " "))")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }

                Text("Projects Database Field-Level Diff")
                    .font(.subheadline.bold())
                List($viewModel.fieldDiffs) { $diff in
                    HStack {
                        Text(diff.field).frame(width: 110, alignment: .leading).font(.caption.bold())
                        Text(diff.currentValue ?? "—").frame(width: 110, alignment: .leading).font(.caption).foregroundStyle(.secondary)
                        TextField("Proposed", text: $diff.proposedValue)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                    }
                }

                HStack {
                    Spacer()
                    Button("Reject") {
                        Task { await viewModel.rejectWrite() }
                    }
                    Button("Approve & Write Record") {
                        Task { await viewModel.approveAndCommitWrite() }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    private var libraryView: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Projects Database (\(viewModel.projectRecords.count) records)")
                    .font(.subheadline.bold())
                List(viewModel.projectRecords) { rec in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(rec.project).font(.caption.bold())
                            Text("· \(rec.status)").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            if let id = rec.recordID {
                                Button("Rollback Last Write") {
                                    Task { await viewModel.rollbackProjectRecord(id: id) }
                                }
                                .font(.caption2)
                            }
                        }
                        if let owner = rec.owner {
                            Text("Owner: \(owner)  Due: \(rec.dueDate ?? "—")")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        if let actions = rec.actionItems, !actions.isEmpty {
                            Text("Actions: \(actions.joined(separator: "; "))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Workflow Library (\(viewModel.savedWorkflows.count) saved)")
                    .font(.subheadline.bold())
                List(viewModel.savedWorkflows) { wf in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(wf.name).font(.caption.bold())
                            Text("v\(wf.version) · \(wf.steps.count) steps · runs: \(wf.usageCount) · \(wf.createdFrom.rawValue)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Forget") {
                            Task { await viewModel.deleteSavedWorkflow(id: wf.workflowID) }
                        }
                        .font(.caption2)
                    }
                }
            }
            .frame(maxWidth: 340)
        }
    }

    private var auditView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SecureField("Gemini Key (stored in non-synced Keychain)", text: $viewModel.geminiInput)
                    .textFieldStyle(.roundedBorder)
                Button("Save Key") {
                    Task { await viewModel.saveGeminiCredential() }
                }
                Toggle("Local Learning", isOn: Binding(
                    get: { viewModel.learningEnabled },
                    set: { next in Task { await viewModel.setLearningOptIn(next) } }
                ))
                Button(viewModel.butlerEnabled ? "Pause Butler" : "Resume Butler") {
                    Task { await viewModel.setButlerEnabled(!viewModel.butlerEnabled) }
                }
                Button("Forget Inferred History") {
                    Task { await viewModel.forgetAllHistory() }
                }
            }

            HStack {
                TextField("Chrome Extension ID (for Native Messaging)", text: $viewModel.chromeExtensionID)
                    .textFieldStyle(.roundedBorder)
                Button("Install Bridge Manifest") {
                    Task { await viewModel.installNativeMessagingManifest() }
                }
            }

            Text("Bridge: \(viewModel.bridgeListening ? "LISTENING" : "IDLE") · Authorized folders: \(viewModel.authorizedFolders.count) · Tools: \(viewModel.registry.toolsByName.count) · consentGeneration: \(viewModel.consentGeneration)")
                .font(.caption)
                .foregroundStyle(.secondary)

            List(viewModel.auditEvents) { event in
                HStack {
                    Text(event.eventType).font(.system(.caption, design: .monospaced).bold())
                    Text(event.summary).font(.caption)
                    Spacer()
                    Text(event.timestamp).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}
