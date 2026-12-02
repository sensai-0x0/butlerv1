import AppKit
import ButlerCore
import Foundation
import SwiftUI

@MainActor
public final class ButlerConsoleViewModel: ObservableObject {
    /// One panel, a few screens. Home is the default; everything else is one step away.
    public enum Screen: Equatable {
        case home
        case review
        case settings
        case activity
    }

    /// Where the meeting-note review stands. Each phase has exactly one primary action.
    public enum ReviewPhase: Equatable {
        case note
        case changes
        case done
    }

    @Published public var screen: Screen = .home
    @Published public var actionsOpen: Bool = false
    @Published public var reviewPhase: ReviewPhase = .note
    @Published public var isWorking: Bool = false
    /// Live activity mirrored from Chrome. Never persisted.
    @Published public var chromeActivity: ChromeActivity?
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
    let mockLLM = MockLLMClient()
    let geminiLLM: GeminiLLMClient
    let clock = SystemClock()
    var activeTask: TaskEnvelope?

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

    /// Deletes kinds 2 and 4 of memory (habits, corrections) and records that it happened.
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
        await bridgeServer?.broadcastConsent()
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
            await bridgeServer?.broadcastConsent()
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
        await bridgeServer?.broadcastConsent()
        await refreshPersistedViews()
    }

    // MARK: - Chrome sync and navigation

    public func applyChromeActivity(_ activity: ChromeActivity) {
        chromeActivity = activity
        chromeConnected = true
    }

    public func workflowArrivedFromChrome(_ workflow: Workflow) async {
        statusBanner = "Saved “\(workflow.name)” from Chrome"
        await refreshPersistedViews()
    }

    public func refreshBridgeStatus() async {
        guard let bridgeServer else { return }
        bridgeListening = await bridgeServer.isListening
        chromeConnected = await bridgeServer.connectedClientCount > 0
        if !chromeConnected { chromeActivity = nil }
    }

    public func open(_ next: Screen) {
        actionsOpen = false
        screen = next
    }

    /// Escape peels back one layer: actions, then the current screen. Returns false at Home,
    /// so the panel closes without dismissing the suggestion.
    public func handleEscape() -> Bool {
        if actionsOpen {
            actionsOpen = false
            return true
        }
        if screen != .home {
            screen = .home
            return true
        }
        return false
    }
}
