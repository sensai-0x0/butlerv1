import Testing
@testable import ButlerQuickBar

struct QuickBarPlannerTests {
    private let routine = QuickBarContext.Suggestion(id: "r1", title: "Run your weekly notes routine", detail: "4 steps", reason: "Done by hand 3 times")
    private let goal = QuickBarContext.GoalCue(id: "g1", text: "Pilot plan, 2 decisions waiting")

    // MARK: One item at a time, by priority

    @Test func pausedWinsOverEverything() throws {
        let item = try #require(QuickBarPlanner.item(for: .init(paused: true, suggestion: routine, goal: goal, learningEnabled: false), snoozed: []))
        #expect(item.kind == .paused)
        #expect(item.primary.intent == .setPaused(false))
        #expect(item.dismiss == nil)
    }

    @Test func suggestionOffersOpenWhyAndNotNow() throws {
        let item = try #require(QuickBarPlanner.item(for: .init(suggestion: routine, goal: goal), snoozed: []))
        #expect(item.kind == .suggestion)
        #expect(item.title == routine.title)
        #expect(item.reason == routine.reason)
        #expect(item.primary.intent == .openSuggestion("r1"))
        #expect(item.dismiss?.intent == .dismissSuggestion("r1"))
    }

    @Test func goalFollowsWhenNoSuggestion() throws {
        let item = try #require(QuickBarPlanner.item(for: .init(goal: goal), snoozed: []))
        #expect(item.kind == .goal)
        #expect(item.detail == goal.text)
        #expect(item.primary.intent == .openGoal("g1"))
        #expect(item.dismiss?.intent == nil)
    }

    @Test func learningPromptOnlyWhenOffAndNotDismissed() throws {
        let item = try #require(QuickBarPlanner.item(for: .init(learningEnabled: false), snoozed: []))
        #expect(item.kind == .learning)
        #expect(item.primary.intent == .enableLearning)
        #expect(item.dismiss?.intent == .dismissLearningPrompt)
        #expect(QuickBarPlanner.item(for: .init(learningEnabled: false, learningPromptDismissed: true), snoozed: []) == nil)
        #expect(QuickBarPlanner.item(for: .init(learningEnabled: true), snoozed: []) == nil)
    }

    @Test func snoozedItemFallsThroughToTheNext() throws {
        let context = QuickBarContext(suggestion: routine, goal: goal)
        let first = try #require(QuickBarPlanner.item(for: context, snoozed: []))
        let next = try #require(QuickBarPlanner.item(for: context, snoozed: [first.id]))
        #expect(next.kind == .goal)
    }

    // MARK: Typed commands

    @Test func emptyQueryHasNoResults() {
        #expect(QuickBarPlanner.results(query: "   ", context: .init()).isEmpty)
    }

    @Test func prefixMatchRanksFirstAndAskIsAlwaysLast() throws {
        let results = QuickBarPlanner.results(query: "pau", context: .init())
        let first = try #require(results.first)
        #expect(first.intent == .setPaused(true))
        #expect(results.last?.intent == .ask("pau"))
    }

    @Test func pausedContextOffersResumeNotPause() {
        let results = QuickBarPlanner.results(query: "butler", context: .init(paused: true))
        #expect(results.contains { $0.intent == .setPaused(false) })
        #expect(!results.contains { $0.intent == .setPaused(true) })
    }

    @Test func keywordsMatch() {
        #expect(QuickBarPlanner.results(query: "stop", context: .init()).first?.intent == .setPaused(true))
        #expect(QuickBarPlanner.results(query: "privacy", context: .init()).first?.intent == .openSection(.privacy))
    }

    @Test func unknownQueryOnlyOffersAsk() {
        let results = QuickBarPlanner.results(query: "  weather in Lisbon ", context: .init())
        #expect(results.count == 1)
        #expect(results[0].intent == .ask("weather in Lisbon"))
        #expect(results[0].title.contains("weather in Lisbon"))
    }
}
