import ButlerCore
import Carbon.HIToolbox
import Foundation

/// A global shortcut Butler can register.
public struct HotkeyCombo: Equatable, Sendable, Identifiable {
    public let id: String
    public let keyCode: UInt32
    public let modifiers: UInt32
    public let label: String

    /// Spec default (docs/butler-uiux.md "Command-first").
    public static let optionSpace = HotkeyCombo(id: "option-space", keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey), label: "⌥Space")
    /// Previous default; used when another app already owns ⌥Space.
    public static let commandShiftB = HotkeyCombo(id: "command-shift-b", keyCode: UInt32(kVK_ANSI_B), modifiers: UInt32(cmdKey | shiftKey), label: "⌘⇧B")
    public static let controlSpace = HotkeyCombo(id: "control-option-space", keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey), label: "⌃⌥Space")

    public static let choices: [HotkeyCombo] = [.optionSpace, .controlSpace, .commandShiftB]

    public static func choice(id: String?) -> HotkeyCombo? {
        choices.first { $0.id == id }
    }
}

/// Stores the user's shortcut locally (never synced) and resolves fallbacks (task-uiux 2.2).
public enum HotkeyPreference {
    private static let key = "butler.hotkey"

    public static func preferred(_ defaults: UserDefaults = .standard) -> HotkeyCombo {
        HotkeyCombo.choice(id: defaults.string(forKey: key)) ?? .optionSpace
    }

    public static func setPreferred(_ combo: HotkeyCombo, _ defaults: UserDefaults = .standard) {
        defaults.set(combo.id, forKey: key)
    }

    /// The preferred combo first, then the remaining choices in order.
    public static func attemptOrder(preferred: HotkeyCombo) -> [HotkeyCombo] {
        [preferred] + HotkeyCombo.choices.filter { $0 != preferred }
    }
}

/// Registers a global shortcut via Carbon `RegisterEventHotKey`, which needs no Accessibility
/// or Input Monitoring permission. Falls back through `HotkeyPreference.attemptOrder` when a
/// combo is already taken, and reports which one is active.
@MainActor
public final class CarbonHotkeyManager {
    nonisolated(unsafe) private var hotKeyRef: EventHotKeyRef?
    nonisolated(unsafe) private var eventHandler: EventHandlerRef?
    private let handler: @MainActor () -> Void

    public private(set) var active: HotkeyCombo?
    public private(set) var wanted: HotkeyCombo

    public init(preferred: HotkeyCombo = HotkeyPreference.preferred(), handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        self.wanted = preferred
        installHandler()
        register(preferred: preferred)
    }

    deinit {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
    }

    /// Re-registers with a new preferred combo. Returns the combo that is now active.
    @discardableResult
    public func register(preferred: HotkeyCombo) -> HotkeyCombo? {
        wanted = preferred
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = nil
        active = nil
        for combo in HotkeyPreference.attemptOrder(preferred: preferred) {
            let hotKeyID = EventHotKeyID(signature: 0x4254_4C52, id: 1) // 'BTLR'
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(combo.keyCode, combo.modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref {
                hotKeyRef = ref
                active = combo
                break
            }
        }
        return active
    }

    /// Non-nil when Butler had to fall back from the user's choice.
    public var fallbackMessage: String? {
        guard let active, active != wanted else { return nil }
        return ButlerCopy.settingsHotkeyFallback(wanted: wanted.label, active: active.label)
    }

    private func installHandler() {
        var eventSpec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData -> OSStatus in
                guard let userData else { return noErr }
                let manager = Unmanaged<CarbonHotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                Task { @MainActor in manager.handler() }
                return noErr
            },
            1,
            &eventSpec,
            selfPtr,
            &eventHandler
        )
    }
}
