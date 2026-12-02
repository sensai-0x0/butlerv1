import ButlerCore
@testable import ButlerMacHostKit
import Foundation
import Testing

@Suite("Panel goal cue (guided-goals G6.5)")
@MainActor
struct PanelGoalCueTests {
    @Test("the cue shows only when the panel is idle, nothing else is active, and Butler is not paused")
    func suppression() {
        let cue = "Plan · 1 decision waiting"
        #expect(PanelGoalCue.isVisible(cue: cue, panelIdle: true, selectionAssistActive: false, paused: false))
        #expect(!PanelGoalCue.isVisible(cue: nil, panelIdle: true, selectionAssistActive: false, paused: false))
        #expect(!PanelGoalCue.isVisible(cue: cue, panelIdle: false, selectionAssistActive: false, paused: false))
        #expect(!PanelGoalCue.isVisible(cue: cue, panelIdle: true, selectionAssistActive: true, paused: false))
        #expect(!PanelGoalCue.isVisible(cue: cue, panelIdle: true, selectionAssistActive: false, paused: true))
    }

    @Test("setting the same cue twice does not republish")
    func dedupes() {
        let settings = PanelSettingsModel(hotkey: HotkeyPreference.preferred())
        var publishes = 0
        let sink = settings.$goalCue.dropFirst().sink { _ in publishes += 1 }
        settings.setGoalCue("A")
        settings.setGoalCue("A")
        settings.setGoalCue(nil)
        #expect(publishes == 2)
        sink.cancel()
    }
}
