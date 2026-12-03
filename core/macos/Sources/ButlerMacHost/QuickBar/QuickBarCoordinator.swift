import AppKit
import ButlerQuickBar
import Combine
import Foundation

/// Connects the Butler bar to the app: how it opens (shortcut, optional double-Control),
/// what it shows (live context or a DEBUG fixture), and settings state for the panel.
/// Every intent except the bar's own learning-prompt dismissal is carried out by `perform`.
@MainActor
final class QuickBarCoordinator {
    private static let fixtureEnvironmentKey = "BUTLER_QUICKBAR_FIXTURE"
    private static let openAppShortcut = "⌘O"

    private let preferences: QuickBarPreferences
    private let permission: AccessibilityPermission
    private let liveContext: () -> QuickBarContext
    private let perform: (QuickBarIntent) -> Void
    private lazy var controller = QuickBarController(theme: .butler, openAppShortcut: Self.openAppShortcut) { [weak self] intent in
        self?.handle(intent)
    }
    private lazy var monitor = DoubleControlMonitor { [weak self] in self?.toggle() }
    private var hotkeys: CarbonHotkeyManager?
    private var permissionWatch: AnyCancellable?

    /// Settings mirror, published through `PanelSettingsModel`.
    var onStateChange: (_ shortcut: String, _ doubleControl: Bool, _ needsAccess: Bool) -> Void = { _, _, _ in }

    init(preferences: QuickBarPreferences, permission: AccessibilityPermission,
         context: @escaping () -> QuickBarContext, perform: @escaping (QuickBarIntent) -> Void) {
        self.preferences = preferences
        self.permission = permission
        self.liveContext = context
        self.perform = perform
    }

    func start() {
        hotkeys = CarbonHotkeyManager(slot: CarbonHotkeyManager.quickBarSlot, preferred: preferences.hotkey,
                                      fallbacks: HotkeyCombo.quickBarChoices) { [weak self] in self?.toggle() }
        applyDoubleControl()
        // Granting or revoking Accessibility in System Settings takes effect without a restart.
        permissionWatch = permission.$isTrusted.removeDuplicates().dropFirst().sink { [weak self] _ in
            Task { @MainActor in self?.applyDoubleControl() }
        }
    }

    var shortcutLabel: String { hotkeys?.active?.label ?? preferences.hotkey.label }

    func toggle() {
        controller.toggle(context: currentContext())
    }

    /// Pushes fresh context into an open bar (a suggestion expired, Butler paused elsewhere).
    func refresh() {
        controller.update(context: currentContext())
    }

    /// Returns whether Accessibility still has to be granted for this to work.
    @discardableResult
    func setDoubleControl(_ enabled: Bool) -> Bool {
        preferences.doubleControlEnabled = enabled
        if enabled { permission.startWatching() }
        return applyDoubleControl() == .needsAccessibility
    }

    func openAccessibilitySettings() {
        permission.startWatching()
        permission.openSystemSettings()
    }

    // MARK: Private

    @discardableResult
    private func applyDoubleControl() -> DoubleControlMonitor.Status {
        permission.refresh()
        let status = monitor.apply(enabled: preferences.doubleControlEnabled, accessibilityTrusted: permission.isTrusted)
        if status != .needsAccessibility { permission.stopWatching() }
        onStateChange(shortcutLabel, preferences.doubleControlEnabled, status == .needsAccessibility)
        return status
    }

    private func handle(_ intent: QuickBarIntent) {
        switch intent {
        case .dismissLearningPrompt:
            preferences.learningPromptDismissed = true
        default:
            perform(intent)
        }
    }

    private func currentContext() -> QuickBarContext {
        #if DEBUG
        if ProcessInfo.processInfo.environment[Self.fixtureEnvironmentKey] == "1" { return .fixture }
        #endif
        return liveContext()
    }
}
