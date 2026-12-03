import ButlerCore
import Carbon.HIToolbox
import Foundation

/// A global shortcut Butler can register.
public struct HotkeyCombo: Hashable, Sendable, Identifiable {
    public let id: String
    public let keyCode: UInt32
    public let modifiers: UInt32
    public let label: String

    /// Spec default (docs/butler-uiux.md "Command-first").
    public static let optionSpace = HotkeyCombo(id: "option-space", keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey), label: "⌥Space")
    /// Previous default; used when another app already owns ⌥Space.
    public static let commandShiftB = HotkeyCombo(id: "command-shift-b", keyCode: UInt32(kVK_ANSI_B), modifiers: UInt32(cmdKey | shiftKey), label: "⌘⇧B")
    public static let controlSpace = HotkeyCombo(id: "control-option-space", keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey), label: "⌃⌥Space")

    /// Butler bar default (ADR-0025); needs no permission.
    public static let commandShiftSpace = HotkeyCombo(id: "command-shift-space", keyCode: UInt32(kVK_Space), modifiers: UInt32(cmdKey | shiftKey), label: "⌘⇧Space")

    public static let choices: [HotkeyCombo] = [.optionSpace, .controlSpace, .commandShiftB]
    public static let quickBarChoices: [HotkeyCombo] = [.commandShiftSpace, .controlSpace]

    public static func choice(id: String?, among list: [HotkeyCombo] = choices) -> HotkeyCombo? {
        list.first { $0.id == id }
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
    public static func attemptOrder(preferred: HotkeyCombo, among list: [HotkeyCombo] = HotkeyCombo.choices) -> [HotkeyCombo] {
        [preferred] + list.filter { $0 != preferred }
    }
}

/// Registers a global shortcut via Carbon `RegisterEventHotKey`, which needs no Accessibility
/// or Input Monitoring permission. Falls back through `HotkeyPreference.attemptOrder` when a
/// combo is already taken, and reports which one is active.
///
/// Several managers can coexist: each owns a `slot` (the hot key ID) and ignores the others' presses.
@MainActor
public final class CarbonHotkeyManager {
    /// Selection assist (the original shortcut).
    public static let assistSlot: UInt32 = 1
    /// The Butler bar.
    public static let quickBarSlot: UInt32 = 2

    nonisolated(unsafe) private var hotKeyRef: EventHotKeyRef?
    nonisolated(unsafe) private var eventHandler: EventHandlerRef?
    private let handler: @MainActor () -> Void
    private let fallbacks: [HotkeyCombo]
    nonisolated let slot: UInt32
    nonisolated static let signature: OSType = 0x4254_4C52 // 'BTLR'

    public private(set) var active: HotkeyCombo?
    public private(set) var wanted: HotkeyCombo

    public init(slot: UInt32 = assistSlot,
                preferred: HotkeyCombo = HotkeyPreference.preferred(),
                fallbacks: [HotkeyCombo] = HotkeyCombo.choices,
                handler: @escaping @MainActor () -> Void) {
        self.slot = slot
        self.handler = handler
        self.fallbacks = fallbacks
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
        for combo in HotkeyPreference.attemptOrder(preferred: preferred, among: fallbacks) {
            let hotKeyID = EventHotKeyID(signature: Self.signature, id: slot)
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
            { _, event, userData -> OSStatus in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                var pressed = EventHotKeyID()
                let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                               nil, MemoryLayout<EventHotKeyID>.size, nil, &pressed)
                let manager = Unmanaged<CarbonHotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                // Another manager's shortcut: let the next handler take it.
                guard status == noErr, pressed.signature == CarbonHotkeyManager.signature, pressed.id == manager.slot else {
                    return OSStatus(eventNotHandledErr)
                }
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
