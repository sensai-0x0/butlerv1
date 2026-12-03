import AppKit
import ButlerCore
import ButlerQuickBar
import Combine

/// The Butler bar's connection to live state and to the app's existing actions.
/// The bar proposes; everything it asks for goes through the same paths as the menu and panel.
extension ButlerAppDelegate {
    func setupQuickBar() {
        quickBar.onStateChange = { [weak self] shortcut, enabled, needsAccess in
            self?.panelSettings.setQuickBarState(shortcut: shortcut, doubleControl: enabled, needsAccess: needsAccess)
        }
        panelSettings.onDoubleControlChange = { [weak self] enabled in self?.quickBar.setDoubleControl(enabled) ?? false }
        panelSettings.onOpenAccessibilitySettings = { [weak self] in self?.quickBar.openAccessibilitySettings() }
        quickBar.start()
        let changes: [AnyPublisher<Void, Never>] = [
            viewModel.$activeCandidate.map { _ in () }.eraseToAnyPublisher(),
            viewModel.$butlerEnabled.map { _ in () }.eraseToAnyPublisher(),
            viewModel.$learningEnabled.map { _ in () }.eraseToAnyPublisher(),
            routineLibrary.$dismissedIDs.map { _ in () }.eraseToAnyPublisher()
        ]
        quickBarUpdates = Publishers.MergeMany(changes).sink { [weak self] in
            Task { @MainActor in self?.quickBar.refresh() }
        }
    }

    func quickBarContext() -> QuickBarContext {
        let routine = RoutinePolicy.suggestion(
            from: routineLibrary.routines,
            frontmostBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
            now: Date(),
            dismissedIDs: routineLibrary.dismissedIDs
        )
        return QuickBarContextBuilder.context(
            paused: !viewModel.butlerEnabled,
            candidate: viewModel.activeCandidate.map {
                .init(id: $0.id, summary: $0.targetSummary, reason: $0.evidence.reason)
            },
            routine: routine.map {
                .init(id: $0.id, name: $0.name, stepCount: $0.steps.count, completions: $0.manualCompletions)
            },
            goal: viewModel.goals.nextDecisionCue,
            learningEnabled: viewModel.learningEnabled,
            learningPromptDismissed: quickBarPreferences.learningPromptDismissed
        )
    }

    func performQuickBar(_ intent: QuickBarIntent) {
        switch intent {
        case let .setPaused(paused):
            // Only act when it changes something; the menu's toggle keeps every surface in sync.
            if paused == viewModel.butlerEnabled { toggleButlerEnabled() }
        case let .openSuggestion(id):
            openSuggestion(QuickBarContextBuilder.target(of: id))
        case let .dismissSuggestion(id):
            dismissSuggestion(QuickBarContextBuilder.target(of: id))
        case let .openGoal(goalID):
            showStudio(.goals)
            Task { await viewModel.goals.open(goalID: goalID) }
        case .enableLearning:
            Task { await viewModel.setLearningOptIn(true) }
        case .dismissLearningPrompt:
            break // Stored by the coordinator.
        case let .openSection(section):
            openSection(section)
        case .openApp:
            showStudio(nil)
        case let .ask(text):
            conversation.input = text
            butlerPanel.show(full: false, tab: .ask)
        }
    }

    private func openSuggestion(_ target: QuickBarContextBuilder.Target?) {
        switch target {
        case .candidate:
            showStudio(.workflow)
        case let .routine(id):
            if let routine = routineLibrary.routines.first(where: { $0.id == id }) { butlerPanel.showRoutine(routine) }
        case nil:
            break
        }
    }

    private func dismissSuggestion(_ target: QuickBarContextBuilder.Target?) {
        switch target {
        case .candidate:
            Task {
                _ = await viewModel.controller.handlePreviewChoice(.dismiss)
                await viewModel.clearActiveCandidate()
                refreshBadge()
            }
        case let .routine(id):
            if let routine = routineLibrary.routines.first(where: { $0.id == id }) { routineLibrary.dismissSuggestion(routine) }
        case nil:
            break
        }
    }

    private func openSection(_ section: QuickBarSection) {
        switch section {
        case .routines: butlerPanel.show(full: true, tab: .routines)
        case .goals: showStudio(.goals)
        case .privacy: showStudio(.settings)
        case .settings: butlerPanel.show(full: true, settingsTab: true)
        }
    }

    private func showStudio(_ section: StudioSection?) {
        butlerPanel.hide()
        if let section { viewModel.studioSectionRequest = section }
        openConsole()
    }
}
