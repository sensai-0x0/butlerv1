import ButlerCore
@testable import ButlerMacHostKit
import Foundation
import Testing

/// Fake on-device model: never used for cloud, and records what it was asked.
private struct FakeModel: AssistModelPort {
    var privacy: PrivacyStatus { .localOnly }
    func availability() async -> ModelAvailability { .available }
    func run(_ action: AssistAction, text: String) async throws -> String { "\(action.rawValue): \(text)" }
}

private func freshDefaults() -> UserDefaults {
    let name = "butler.panel.tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

@Suite("Butler panel (task-uiux 3.4, 5.3, 6.2)")
@MainActor
struct PanelHostTests {
    private func makeModel() -> ButlerPanelModel {
        let assist = SelectionAssistController(
            permission: AccessibilityPermission(),
            policy: AppPolicy(defaults: freshDefaults()),
            model: FakeModel()
        )
        return ButlerPanelModel(assist: assist, notes: LocalMarkdownNotesConnector())
    }

    @Test("an instruction with no selection asks for one instead of guessing")
    func noSelection() {
        let model = makeModel()
        model.instruction = "summarize this"
        model.submit()
        #expect(model.phase == .needsInput(PaletteInterpreter.noSelectionQuestion))
    }

    @Test("unsupported instructions get a specific question")
    func unsupported() {
        let model = makeModel()
        model.instruction = "book a flight to Lisbon"
        model.submit()
        #expect(model.phase == .needsInput(PaletteInterpreter.unsupportedQuestion))
    }

    @Test("reset clears the instruction and outcome")
    func resetClears() {
        let model = makeModel()
        model.instruction = "explain"
        model.submit()
        model.reset()
        #expect(model.instruction.isEmpty)
        #expect(model.phase == .idle)
    }

    @Test("panel placement defaults to the palette and persists")
    func placement() {
        let defaults = freshDefaults()
        #expect(PanelPlacement.stored(defaults) == .palette)
        PanelPlacement.store(.dockedRight, defaults)
        #expect(PanelPlacement.stored(defaults) == .dockedRight)
    }

    @Test("choosing a hotkey stores it and surfaces any fallback note")
    func hotkeySetting() {
        let settings = PanelSettingsModel(hotkey: .optionSpace)
        settings.onHotkeyChange = { _ in "fallback note" }
        settings.chooseHotkey(.controlSpace)
        #expect(settings.hotkey == .controlSpace)
        #expect(settings.hotkeyNote == "fallback note")
        HotkeyPreference.setPreferred(.optionSpace)
    }

    @Test("disabling the current app with nothing selected is a no-op on state")
    func disableWithoutContext() {
        let assist = SelectionAssistController(
            permission: AccessibilityPermission(),
            policy: AppPolicy(defaults: freshDefaults()),
            model: FakeModel()
        )
        assist.disableCurrentApp()
        #expect(assist.state == .dormant)
    }
}
