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
    @Published public var fieldDiffs: [FieldDiff] = []
    @Published public var proposedRecord: ProjectsRecord?
    @Published public var auditEvents: [AuditEvent] = []
    @Published public var authorizedFolders: [String] = []
    @Published public var learningEnabled: Bool = false
    @Published public var consentGeneration: Int = 0
    @Published public var hasGeminiCredential: Bool = false
    @Published public var geminiInput: String = ""
    @Published public var statusBanner: String = "Ready — 0 unapproved writes"
    @Published public var highlightedLine: Int?

    public let controller: Controller
    public let registry: ToolRegistry
    public let store: EncryptedStore
    public let keychain: KeychainService
    public let notesConnector: LocalMarkdownNotesConnector
    public let projectsDB: LocalProjectsDatabaseConnector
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
        projectsDB: LocalProjectsDatabaseConnector
    ) {
        self.controller = controller
        self.registry = registry
        self.store = store
        self.keychain = keychain
        self.notesConnector = notesConnector
        self.projectsDB = projectsDB
        self.geminiLLM = GeminiLLMClient(keychain: keychain)
    }

    public func bootstrap() async {
        try? await projectsDB.seedCanonicalFixtureIfEmpty(nowISO: clock.iso8601Now())
        learningEnabled = await keychain.isLearningEnabled()
        consentGeneration = await keychain.currentConsentGeneration()
        hasGeminiCredential = ((try? await keychain.loadGeminiSecret())?.isEmpty == false)
        authorizedFolders = await notesConnector.listAuthorizedFolders()
        auditEvents = (try? await store.listAuditEvents()) ?? []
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
                    summary: "User authorized a local Notes folder"
                ))
                auditEvents = (try? await store.listAuditEvents()) ?? []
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
        auditEvents = (try? await store.listAuditEvents()) ?? []
        selectedTab = .proposal
    }

    public func runReadStepsAndBuildDiff() async {
        do {
            _ = try WorkflowPlanner.validateDAG(planSteps, registry: registry)
            let client: LLMClientPort = hasGeminiCredential ? geminiLLM : mockLLM
            let extracted = try await client.extractStructuredFacts(noteText: rawNoteText, sourceID: sourceRef)
            let draft = try await client.draftProjectUpdate(extraction: extracted, templateHint: nil)
            let schema = try await projectsDB.describeSchema()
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
            proposedRecord = diffTuple.proposedRecord
            fieldDiffs = diffTuple.diffs
            statusBanner = "Schema verified · Awaiting explicit approval"
            try? await store.appendAuditEvent(AuditEvent(
                eventID: UUID().uuidString,
                timestamp: clock.iso8601Now(),
                eventType: "review.diff_ready",
                summary: "Generated grounded extraction and Projects diff for \(extracted.projectName)"
            ))
            auditEvents = (try? await store.listAuditEvents()) ?? []
            selectedTab = .review
        } catch {
            statusBanner = "Blocked: \(error.localizedDescription)"
        }
    }

    public func approveAndCommitWrite() async {
        guard var record = proposedRecord else { return }
        // Apply any inline field edits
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
        let targetID = record.recordID ?? "proj_q3_onboarding"
        let idempotencyKey = ToolRegistry.makeIdempotencyKey(taskID: taskID, targetRecord: targetID, operation: "database.update_page_properties")

        do {
            _ = try await projectsDB.describeSchema()
            if record.recordID != nil {
                let res = try await projectsDB.updatePageProperties(recordID: targetID, record: record, idempotencyKey: idempotencyKey)
                proposedRecord = res.updated
            } else {
                proposedRecord = try await projectsDB.createPage(record, idempotencyKey: idempotencyKey)
            }
            statusBanner = "Approved & committed idempotently (\(idempotencyKey))"
            try? await store.appendAuditEvent(AuditEvent(
                eventID: UUID().uuidString,
                timestamp: clock.iso8601Now(),
                eventType: "approval.approved",
                actor: "user",
                summary: "Approved Projects DB write for \(record.project) with rollback snapshot"
            ))
            auditEvents = (try? await store.listAuditEvents()) ?? []
        } catch {
            statusBanner = "Write failed safely: \(error.localizedDescription)"
        }
    }

    public func rejectWrite() async {
        statusBanner = "Rejected — 0 writes committed"
        try? await store.appendAuditEvent(AuditEvent(
            eventID: UUID().uuidString,
            timestamp: clock.iso8601Now(),
            eventType: "approval.rejected",
            actor: "user",
            summary: "Rejected proposed Projects DB write"
        ))
        auditEvents = (try? await store.listAuditEvents()) ?? []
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
        auditEvents = (try? await store.listAuditEvents()) ?? []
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
                Text("Butler · Workflow Mirror")
                    .font(.headline)
                Spacer()
                Text(viewModel.statusBanner)
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
                    .frame(height: 80)
                    .border(Color.secondary.opacity(0.3))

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

    private var auditView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SecureField("Gemini Key (stored in non-synced Keychain)", text: $viewModel.geminiInput)
                    .textFieldStyle(.roundedBorder)
                Button("Save Key") {
                    Task { await viewModel.saveGeminiCredential() }
                }
                Button("Forget Inferred History") {
                    Task { await viewModel.forgetAllHistory() }
                }
            }
            Text("Learning: \(viewModel.learningEnabled ? "ON" : "OFF") · consentGeneration: \(viewModel.consentGeneration)")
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
