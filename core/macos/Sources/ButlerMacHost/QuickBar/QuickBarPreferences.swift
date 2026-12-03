import Foundation

/// The Butler bar's local, never-synced choices. Double-Control is off by default (ADR-0025).
public final class QuickBarPreferences {
    enum Key {
        static let doubleControl = "butler.quickBar.doubleControl"
        static let learningPromptDismissed = "butler.quickBar.learningPromptDismissed"
        static let hotkey = "butler.quickBar.hotkey"
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var doubleControlEnabled: Bool {
        get { defaults.bool(forKey: Key.doubleControl) }
        set { defaults.set(newValue, forKey: Key.doubleControl) }
    }

    public var learningPromptDismissed: Bool {
        get { defaults.bool(forKey: Key.learningPromptDismissed) }
        set { defaults.set(newValue, forKey: Key.learningPromptDismissed) }
    }

    public var hotkey: HotkeyCombo {
        get {
            HotkeyCombo.choice(id: defaults.string(forKey: Key.hotkey), among: HotkeyCombo.quickBarChoices)
                ?? HotkeyCombo.quickBarChoices[0]
        }
        set { defaults.set(newValue.id, forKey: Key.hotkey) }
    }
}
