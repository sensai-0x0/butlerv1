import ButlerCore
import Combine
import Foundation

/// App-level actions the panel can trigger. The app delegate supplies the closures so the
/// panel never reaches into the delegate or the console view model directly.
@MainActor
public final class PanelSettingsModel: ObservableObject {
    @Published public var hotkey: HotkeyCombo
    @Published public private(set) var hotkeyNote: String?
    @Published public private(set) var paused = false
    /// "Business plan · 1 decision waiting", or nil (guided-goals G6.5).
    @Published public private(set) var goalCue: String?

    var onHotkeyChange: (HotkeyCombo) -> String? = { _ in nil }
    var onTogglePause: () -> Void = {}
    var onOpenConsole: () -> Void = {}
    var onOpenGoal: () -> Void = {}

    public init(hotkey: HotkeyCombo = HotkeyPreference.preferred()) {
        self.hotkey = hotkey
    }

    func chooseHotkey(_ combo: HotkeyCombo) {
        HotkeyPreference.setPreferred(combo)
        hotkey = combo
        hotkeyNote = onHotkeyChange(combo)
    }

    func setPaused(_ value: Bool) {
        paused = value
    }

    func setGoalCue(_ text: String?) {
        if goalCue != text { goalCue = text }
    }
}

/// When the panel may show the goal cue: lowest priority, never over other work (G6.5).
enum PanelGoalCue {
    static func isVisible(cue: String?, panelIdle: Bool, selectionAssistActive: Bool, paused: Bool) -> Bool {
        cue != nil && panelIdle && !selectionAssistActive && !paused
    }
}
