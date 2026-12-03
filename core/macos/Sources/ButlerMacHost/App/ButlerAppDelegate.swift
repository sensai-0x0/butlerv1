import AppKit
import Combine
import ButlerCore
import ButlerIntelligenceHost
import Foundation
import os
import SwiftUI

private let appLogger = Logger(subsystem: "com.metacogna.butler", category: "app")

@MainActor
public final class ButlerAppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var hotkeyManager: CarbonHotkeyManager?
    private var onboardingPanel: ContextCardPanel?
    private var privacyWatch: AnyCancellable?
    private var enabledWatch: AnyCancellable?
    private var goalCueUpdates: AnyCancellable?
    var quickBarUpdates: AnyCancellable?
    /// On-device crash and hang diagnostics (docs/observability.md, O1). Never leaves the Mac on its own.
    private let metricKit = MetricKitCollector()
    let quickBarPreferences = QuickBarPreferences()
    lazy var quickBar = QuickBarCoordinator(
        preferences: quickBarPreferences, permission: permission,
        context: { [unowned self] in quickBarContext() },
        perform: { [weak self] intent in self?.performQuickBar(intent) }
    )

    private let permission = AccessibilityPermission()
    private let appPolicy = AppPolicy()
    private lazy var assist = SelectionAssistController(permission: permission, policy: appPolicy)
    let panelSettings = PanelSettingsModel()
    lazy var routineLibrary = RoutineLibrary(store: viewModel.store)
    private lazy var routineRunner = RoutineRunner(library: routineLibrary, assist: assist, notes: viewModel.notesConnector)
    private lazy var memoryIndex = LocalMemoryIndex(store: viewModel.store, notes: viewModel.notesConnector)
    private lazy var goalCenter: SuggestedGoalCenter = makeGoalCenter()
    private lazy var lessonCenter = LessonCenter(store: viewModel.store)
    private lazy var supervisor = SupervisorController(
        store: viewModel.store, keychain: viewModel.keychain, consent: viewModel.keychain,
        hostHandler: makeSupervisorHostHandler())
    private lazy var intelligenceRuntime = IntelligenceRuntimeController(
        keychain: viewModel.keychain, audit: StoreRuntimeAuditSink(store: viewModel.store),
        providerCredentials: viewModel.providerCredentials,
        tracing: viewModel.developmentTracingOptions,
        runtimeLogLevel: viewModel.environment.config.runtimeLogLevel,
        memory: memoryIndex, goals: goalCenter, toolStore: viewModel.store,
        callObserver: RuntimeTraceRecorder(store: viewModel.store, supervisor: supervisor.feed).observer,
        lessons: lessonCenter
    )
    lazy var conversation: ConversationViewModel = makeConversation()
    lazy var butlerPanel: ButlerPanelController = makeButlerPanel()
    private lazy var routineSuggester = RoutineSuggester(library: routineLibrary, assist: assist) { [weak self] routine in
        self?.butlerPanel.showRoutine(routine)
    }

    let viewModel: ButlerConsoleViewModel
    private let bridgeServer: BridgeServerActor

    /// The glass panel (Glass & Enso): it drops from the menu-bar mark, and its Focus mode hosts the Studio.
    private func makeButlerPanel() -> ButlerPanelController {
        let controller = ButlerPanelController(
            model: ButlerPanelModel(assist: assist, notes: viewModel.notesConnector),
            settings: panelSettings, console: viewModel, library: routineLibrary, runner: routineRunner,
            conversation: conversation, runtime: intelligenceRuntime, goals: goalCenter, lessons: lessonCenter,
            supervisor: supervisor
        )
        controller.anchor = { [weak self] in
            guard let button = self?.statusItem?.button, let window = button.window else { return nil }
            return window.convertToScreen(button.convert(button.bounds, to: nil))
        }
        // Opening the panel reveals the suggestion; closing it cancels the reveal without dismissing.
        controller.onShow = { [weak self] in
            guard let self, viewModel.activeCandidate != nil else { return }
            Task { _ = await self.viewModel.controller.openPreview() }
        }
        controller.onHide = { [weak self] in
            Task {
                _ = await self?.viewModel.controller.handlePreviewChoice(.cancel)
                self?.refreshStatusBadge()
            }
        }
        controller.services.onTogglePause = { [weak self] in self?.toggleButlerEnabledFromMenu() }
        controller.services.onAcceptCandidate = { [weak controller] in
            controller?.show(.studio(.workflow), focus: true)
        }
        controller.services.onDismissCandidate = { [weak self] in
            guard let self else { return }
            Task {
                _ = await self.viewModel.controller.handlePreviewChoice(.dismiss)
                await self.viewModel.clearActiveCandidate()
                self.refreshStatusBadge()
            }
        }
        return controller
    }

    private func makeGoalCenter() -> SuggestedGoalCenter {
        let center = SuggestedGoalCenter(store: viewModel.store)
        center.planner = SuggestedGoalPlanner { [unowned self] in try await self.intelligenceRuntime.connection() }
        return center
    }

    private func makeConversation() -> ConversationViewModel {
        let model = ConversationViewModel(store: viewModel.store) { [unowned self] in
            try await self.intelligenceRuntime.connection()
        }
        model.tools = { [unowned self] in await self.intelligenceRuntime.proposableTools() }
        model.supervisor = supervisor.feed
        model.interpreter = IntentInterpreter { [unowned self] in try await self.intelligenceRuntime.connection() }
        let index = memoryIndex
        model.reveal = { ref in await index.reveal(ref) }
        return model
    }

    public init(viewModel: ButlerConsoleViewModel, bridgeServer: BridgeServerActor) {
        self.viewModel = viewModel
        self.bridgeServer = bridgeServer
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Single-instance check
        if let bundleID = Bundle.main.bundleIdentifier {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            if running.count > 1 {
                appLogger.info("Another Butler instance is already active; exiting cleanly.")
                NSApp.terminate(nil)
                return
            }
        }

        // Silent LSUIElement menu-bar setup (zero Dock icon, zero startup TCC prompts)
        NSApp.setActivationPolicy(.accessory)
        setupMainMenu()
        setupStatusItem()

        hotkeyManager = CarbonHotkeyManager { [weak self] in
            self?.assist.hotkeyPressed()
        }
        assist.shortcutLabel = { [weak self] in self?.hotkeyManager?.active?.label ?? "" }
        assist.onOpenPanel = { [weak self] in self?.butlerPanel.toggle() }
        panelSettings.onHotkeyChange = { [weak self] combo in
            self?.hotkeyManager?.register(preferred: combo)
            return self?.hotkeyManager?.fallbackMessage
        }
        panelSettings.onTogglePause = { [weak self] in self?.toggleButlerEnabledFromMenu() }
        panelSettings.onOpenConsole = { [weak self] in self?.openConsoleFromMenu() }
        panelSettings.onOpenGoal = { [weak self] in
            guard let self, let cue = viewModel.goals.nextDecisionCue else { return }
            butlerPanel.show(.goals)
            Task { await self.viewModel.goals.open(goalID: cue.goalID) }
        }
        goalCueUpdates = viewModel.goals.objectWillChange.sink { [weak self] _ in
            Task { @MainActor in
                self?.panelSettings.setGoalCue(self?.viewModel.goals.nextDecisionCue?.text)
                self?.quickBar.refresh()
            }
        }
        setupQuickBar()
        metricKit.start()
        // AXIsProcessTrusted() never prompts, so starting here keeps launch free of TCC prompts.
        assist.start()
        assist.onApplied = { [weak self] app in
            Task { await self?.routineLibrary.record(app: app, summary: ButlerCopy.applyDone) }
        }
        privacyWatch = assist.$privacy.removeDuplicates().sink { [weak self] _ in
            Task { @MainActor in self?.refreshStatusBadge() }
        }
        // Keep the menu bar, compact panel, browser, and console on one consent state regardless
        // of which surface initiated the pause or resume.
        enabledWatch = viewModel.$butlerEnabled.removeDuplicates().sink { [weak self] enabled in
            guard let self else { return }
            self.assist.setPaused(!enabled)
            self.panelSettings.setPaused(!enabled)
            self.refreshStatusBadge()
        }

        Task {
            await bridgeServer.setUIEventHandler { [weak self] event in
                await self?.handleBridgeEvent(event)
            }
            do {
                try await bridgeServer.start()
            } catch {
                appLogger.error("Failed to start butler-bridge AF_UNIX listener.")
            }
            viewModel.intelligenceRuntime = intelligenceRuntime
            let feed = supervisor.feed
            intelligenceRuntime.supervisorObserver = { payload, requestID in
                await feed.record { [try $0.observation(payload, requestID: requestID)] }
            }
            let governor = SupervisorGovernor(store: viewModel.store, keychain: viewModel.keychain,
                                              runtime: intelligenceRuntime)
            governor.client = { [weak supervisor] in supervisor?.connectedClient }
            supervisor.governor = governor
            // An approved bundle survives a relaunch: the runtime's first start uses it (ADR-0022).
            if let bundle = governor.runningBundle, FileManager.default.fileExists(atPath: bundle.path) {
                intelligenceRuntime.prepareBundle(bundle)
            }
            await viewModel.bootstrap()
            await intelligenceRuntime.refresh()
            viewModel.supervisor = supervisor
            goalCenter.supervisor = supervisor.feed
            lessonCenter.supervisor = supervisor.feed
            await supervisor.refresh()
            await goalCenter.load()
            await lessonCenter.load()
            await routineLibrary.load()
            routineSuggester.start()
            refreshStatusBadge()
            #if DEBUG
            GlassReview.apply(to: butlerPanel, console: viewModel)
            #endif
        }
    }

    /// The Supervisor's model calls go through the same runtime, consent and routing as everything else (S5).
    private func makeSupervisorHostHandler() -> SupervisorClient.HostHandler {
        let handler = SupervisorHostHandler(connection: { [weak self] in
            guard let runtime = await MainActor.run(body: { self?.intelligenceRuntime }) else {
                throw RuntimeHostError.protocolViolation("Butler is shutting down")
            }
            return try await runtime.connection()
        }, budget: SupervisorCallBudget(persistence: .standard))
        return { method, params in await handler.handle(method: method, params: params) }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        Task {
            await bridgeServer.stop()
        }
        // Give the runtime a bounded chance to shut down cleanly; the supervisor terminates it otherwise.
        let runtime = intelligenceRuntime
        let supervisor = supervisor
        let done = DispatchSemaphore(value: 0)
        Task { @MainActor in
            await supervisor.stop()
            await runtime.shutdown()
            done.signal()
        }
        let deadline = Date().addingTimeInterval(3)
        while done.wait(timeout: .now()) == .timedOut, Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
    }

    /// Minimal Application + Edit menu so Cmd+C / Cmd+V / Cmd+A / Cmd+Z / Cmd+Q
    /// work reliably inside SwiftUI TextEditor/TextField in an LSUIElement app.
    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "Quit Butler", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appMenuItem.submenu = appMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        editMenu.addItem(NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z"))
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenuItem.submenu = editMenu

        NSApp.mainMenu = mainMenu
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(statusItemClicked(_:))
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        item.button?.imagePosition = .imageLeading
        self.statusItem = item
        applyStatusBadge(.idle)
    }

    private enum StatusBadge {
        case idle, suggestion, paused
    }

    /// The menu-bar mark is the live enso (Glass & Enso): open while listening, closed in enso
    /// green with "1" when there is a suggestion, and a wide gap when paused.
    private func applyStatusBadge(_ badge: StatusBadge) {
        guard let button = statusItem?.button else { return }
        switch badge {
        case .idle:
            button.image = EnsoMenuBarIcon.image(for: .listening)
            button.title = ""
            button.setAccessibilityLabel("Butler, \(assist.privacy.title)")
        case .suggestion:
            button.image = EnsoMenuBarIcon.image(for: .offering)
            button.title = " 1"
            button.setAccessibilityLabel("Butler, 1 suggestion for the active context")
        case .paused:
            button.image = EnsoMenuBarIcon.image(for: .paused)
            button.title = ""
            button.setAccessibilityLabel("Butler paused")
        }
        button.toolTip = button.accessibilityLabel()
    }

    @objc private func statusItemClicked(_ sender: Any?) {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showStatusMenu()
            return
        }
        butlerPanel.toggle()
    }

    /// Menu order from task-uiux 3.1: status line, open, pause, what Butler can see, settings, quit.
    private func showStatusMenu() {
        guard let button = statusItem?.button else { return }
        let menu = NSMenu()

        let status = NSMenuItem(title: "\(assist.privacy.title): \(assist.privacy.detail)", action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        if let fallback = hotkeyManager?.fallbackMessage {
            let note = NSMenuItem(title: fallback, action: nil, keyEquivalent: "")
            note.isEnabled = false
            menu.addItem(note)
        }
        menu.addItem(NSMenuItem.separator())

        let shortcut = hotkeyManager?.active.map { " (\($0.label))" } ?? ""
        menu.addItem(NSMenuItem(title: ButlerCopy.menuOpen + shortcut, action: #selector(openButlerPanel), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "\(ButlerCopy.quickbarMenu) (\(quickBar.shortcutLabel))", action: #selector(toggleQuickBar), keyEquivalent: ""))
        if let candidate = viewModel.activeCandidate {
            menu.addItem(NSMenuItem(title: "Butler · 1 — \(candidate.targetSummary)", action: #selector(openConsoleFromMenu), keyEquivalent: ""))
        }
        let pauseTitle = viewModel.butlerEnabled ? ButlerCopy.menuPause : ButlerCopy.menuResume
        menu.addItem(NSMenuItem(title: pauseTitle, action: #selector(toggleButlerEnabledFromMenu), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: ButlerCopy.menuWhatCanSee, action: #selector(openWhatButlerSees), keyEquivalent: ""))
        if !permission.isTrusted || !appPolicy.onboarded {
            menu.addItem(NSMenuItem(title: ButlerCopy.permissionAccessibilityOpen + "…", action: #selector(showAccessibilityOnboarding), keyEquivalent: ""))
        }
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: ButlerCopy.menuSettings, action: #selector(openButlerSettings), keyEquivalent: ","))
        menu.addItem(NSMenuItem(title: ButlerCopy.menuWorkflowMirror, action: #selector(openConsoleFromMenu), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: ButlerCopy.menuActiveReflection, action: #selector(openActiveReflectionFromMenu), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: ButlerCopy.menuQuit, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        statusItem?.menu = menu
        button.performClick(nil)
        statusItem?.menu = nil
    }

    @objc private func openButlerPanel() { butlerPanel.show() }
    @objc private func toggleQuickBar() { quickBar.toggle() }
    @objc private func openWhatButlerSees() { butlerPanel.show(.privacy) }
    @objc private func openButlerSettings() { butlerPanel.show(.studio(.settings), focus: true) }

    /// Explains Accessibility access before opening System Settings (task-uiux 5.1).
    @objc private func showAccessibilityOnboarding() {
        let panel = onboardingPanel ?? ContextCardPanel()
        let size = panel.host(AccessibilityOnboardingView(permission: permission, policy: appPolicy) { [weak self] in
            self?.onboardingPanel?.orderOut(nil)
            self?.assist.start()
        })
        panel.onEscape = { [weak panel] in panel?.orderOut(nil) }
        let screen = NSScreen.main?.visibleFrame ?? .zero
        panel.setFrame(NSRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2,
                              width: size.width, height: size.height), display: true)
        panel.makeKeyAndOrderFront(nil)
        onboardingPanel = panel
    }

    /// The Studio now lives inside the glass panel's Focus mode.
    @objc private func openConsoleFromMenu() {
        butlerPanel.show(.studio(.workflow), focus: true)
    }

    @objc private func openActiveReflectionFromMenu() {
        Task {
            await viewModel.openActiveReflection()
            butlerPanel.show(.studio(.reflection), focus: true)
        }
    }

    func toggleButlerEnabled() { toggleButlerEnabledFromMenu() }
    func refreshBadge() { refreshStatusBadge() }
    func openConsole() { openConsoleFromMenu() }

    @objc private func toggleButlerEnabledFromMenu() {
        Task {
            await viewModel.setButlerEnabled(!viewModel.butlerEnabled)
            assist.setPaused(!viewModel.butlerEnabled)
            panelSettings.setPaused(!viewModel.butlerEnabled)
            refreshStatusBadge()
        }
    }

    public func toggleConsole() {
        butlerPanel.isVisible ? butlerPanel.hide() : openConsoleFromMenu()
    }

    private func handleBridgeEvent(_ event: BridgeUIEvent) async {
        switch event {
        case let .contextCaptured(noteText, sourceRef, _, candidate):
            await viewModel.ingestChromeContext(noteText: noteText, sourceRef: sourceRef, candidate: candidate)
            refreshStatusBadge()
        case .candidateCleared:
            await viewModel.clearActiveCandidate()
            refreshStatusBadge()
        case let .consentChanged(enabled, learning):
            await viewModel.syncConsentFromBridge(enabled: enabled, learningEnabled: learning)
            assist.setPaused(!enabled)
            refreshStatusBadge()
        case .actionExecuted:
            refreshStatusBadge()
        case let .workflowDraftReceived(name):
            await routineLibrary.reloadChromeDrafts()
            await viewModel.workflowArrivedFromChrome(name: name)
        case let .chromeActivity(activity):
            viewModel.applyChromeActivity(activity)
        case let .activeReflectionRequested(draftId):
            await viewModel.openActiveReflection(draftID: draftId)
            butlerPanel.show(.studio(.reflection), focus: true)
        }
    }

    private func refreshStatusBadge() {
        Task {
            let state = await viewModel.controller.state
            let enabled = await viewModel.controller.enabled
            await MainActor.run {
                if !enabled {
                    self.applyStatusBadge(.paused)
                } else if state == .available || state == .previewing {
                    self.applyStatusBadge(.suggestion)
                } else {
                    self.applyStatusBadge(.idle)
                }
            }
        }
    }
}
