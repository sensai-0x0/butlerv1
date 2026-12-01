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

    var onHotkeyChange: (HotkeyCombo) -> String? = { _ in nil }
    var onTogglePause: () -> Void = {}
    var onOpenConsole: () -> Void = {}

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
}
