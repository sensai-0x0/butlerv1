import ButlerCore
import ButlerQuickBar
import Foundation
import Testing
@testable import ButlerMacHostKit

struct QuickBarPreferencesTests {
    private func defaults() -> UserDefaults {
        let suite = "butler.tests.quickbar.\(UUID().uuidString)"
        return UserDefaults(suiteName: suite) ?? .standard
    }

    @Test func defaultsAreOffAndCommandShiftSpace() {
        let prefs = QuickBarPreferences(defaults: defaults())
        #expect(!prefs.doubleControlEnabled)
        #expect(!prefs.learningPromptDismissed)
        #expect(prefs.hotkey == .commandShiftSpace)
    }

    @Test func choicesPersist() {
        let store = defaults()
        let prefs = QuickBarPreferences(defaults: store)
        prefs.doubleControlEnabled = true
        prefs.learningPromptDismissed = true
        prefs.hotkey = .controlSpace
        let reread = QuickBarPreferences(defaults: store)
        #expect(reread.doubleControlEnabled)
        #expect(reread.learningPromptDismissed)
        #expect(reread.hotkey == .controlSpace)
    }

    @Test func unknownStoredHotkeyFallsBackToDefault() {
        let store = defaults()
        store.set("nonsense", forKey: QuickBarPreferences.Key.hotkey)
        #expect(QuickBarPreferences(defaults: store).hotkey == .commandShiftSpace)
    }
}

struct QuickBarHotkeyOrderTests {
    @Test func quickBarTriesItsOwnChoicesOnly() {
        let order = HotkeyPreference.attemptOrder(preferred: .controlSpace, among: HotkeyCombo.quickBarChoices)
        #expect(order == [.controlSpace, .commandShiftSpace])
    }

    @Test func assistOrderIsUnchanged() {
        #expect(HotkeyPreference.attemptOrder(preferred: .optionSpace) == HotkeyCombo.choices)
    }
}

struct QuickBarContextBuilderTests {
    private let candidate = QuickBarContextBuilder.CandidateCue(id: "c1", summary: "Open client.ts", reason: "You usually go there next")
    private let routine = QuickBarContextBuilder.RoutineCue(id: "r1", name: "weekly notes", stepCount: 4, completions: 3)

    @Test func candidateWinsOverRoutine() throws {
        let context = QuickBarContextBuilder.context(paused: false, candidate: candidate, routine: routine, goal: nil,
                                                     learningEnabled: true, learningPromptDismissed: false)
        let suggestion = try #require(context.suggestion)
        #expect(suggestion.title == "Open client.ts")
        #expect(suggestion.reason == "You usually go there next")
        #expect(QuickBarContextBuilder.target(of: suggestion.id) == .candidate("c1"))
    }

    @Test func routineUsesPlainLanguage() throws {
        let context = QuickBarContextBuilder.context(paused: false, candidate: nil, routine: routine, goal: nil,
                                                     learningEnabled: true, learningPromptDismissed: false)
        let suggestion = try #require(context.suggestion)
        #expect(suggestion.title == ButlerCopy.quickbarRoutineTitle(name: "weekly notes"))
        #expect(suggestion.detail == ButlerCopy.quickbarRoutineDetail(steps: "4"))
        #expect(suggestion.reason == ButlerCopy.quickbarRoutineReason(count: "3"))
        #expect(QuickBarContextBuilder.target(of: suggestion.id) == .routine("r1"))
    }

    @Test func passesConsentAndGoalThrough() {
        let context = QuickBarContextBuilder.context(paused: true, candidate: nil, routine: nil,
                                                     goal: (goalID: "g1", text: "Pilot plan, 1 decision waiting"),
                                                     learningEnabled: false, learningPromptDismissed: true)
        #expect(context.paused)
        #expect(context.goal == .init(id: "g1", text: "Pilot plan, 1 decision waiting"))
        #expect(!context.learningEnabled)
        #expect(context.learningPromptDismissed)
    }

    @Test func unknownTargetIsRejected() {
        #expect(QuickBarContextBuilder.target(of: "something-else") == nil)
        #expect(QuickBarContextBuilder.target(of: "routine:") == nil)
    }
}
