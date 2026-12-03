import Testing
@testable import ButlerQuickBar

@MainActor
struct QuickBarModelTests {
    private let routine = QuickBarContext.Suggestion(id: "r1", title: "Run your weekly notes routine", detail: "4 steps", reason: "Done by hand 3 times")
    private let goal = QuickBarContext.GoalCue(id: "g1", text: "Pilot plan, 2 decisions waiting")

    private final class Spy {
        var intents: [QuickBarIntent] = []
        var closes = 0
    }

    private func make(_ context: QuickBarContext = .init()) -> (QuickBarModel, Spy) {
        let spy = Spy()
        let model = QuickBarModel(perform: { spy.intents.append($0) }, close: { spy.closes += 1 })
        model.present(context)
        return (model, spy)
    }

    @Test func rowShowsOnlyWhenThereIsSomethingToShow() {
        let (quiet, _) = make()
        #expect(!quiet.rowVisible)
        #expect(quiet.presence == .idle)
        let (offering, _) = make(.init(suggestion: routine))
        #expect(offering.rowVisible)
        #expect(offering.presence == .offering)
        let (paused, _) = make(.init(paused: true))
        #expect(paused.presence == .paused)
    }

    @Test func returnRunsThePrimaryActionAndCloses() {
        let (model, spy) = make(.init(suggestion: routine))
        model.submit()
        #expect(spy.intents == [.openSuggestion("r1")])
        #expect(spy.closes == 1)
    }

    @Test func notNowKeepsTheBarOpenAndShowsTheNextItem() throws {
        let (model, spy) = make(.init(suggestion: routine, goal: goal))
        let dismiss = try #require(model.item?.dismiss)
        model.run(dismiss)
        #expect(spy.intents == [.dismissSuggestion("r1")])
        #expect(spy.closes == 0)
        #expect(model.item?.kind == .goal)
        model.run(try #require(model.item?.dismiss))
        #expect(model.item == nil)
        #expect(!model.rowVisible)
    }

    @Test func escapeClosesWithoutDismissingOrRunning() {
        let (model, spy) = make(.init(suggestion: routine))
        model.cancel()
        #expect(spy.intents.isEmpty)
        #expect(spy.closes == 1)
        model.present(.init(suggestion: routine))
        #expect(model.item?.kind == .suggestion)
    }

    @Test func typingSwitchesToResultsAndArrowsCycle() {
        let (model, spy) = make(.init(suggestion: routine))
        model.query = "show"
        #expect(model.isTyping)
        #expect(model.results.count >= 3)
        #expect(model.selection == 0)
        model.move(by: -1)
        #expect(model.selection == model.results.count - 1)
        model.move(by: 1)
        #expect(model.selection == 0)
        model.move(by: 1)
        let expected = model.results[1].intent
        model.submit()
        #expect(spy.intents == [expected])
        #expect(spy.closes == 1)
    }

    @Test func newQueryResetsSelectionAndReason() {
        let (model, _) = make(.init(suggestion: routine))
        model.toggleReason()
        #expect(model.showReason)
        model.query = "go"
        model.move(by: 1)
        model.query = "goa"
        #expect(model.selection == 0)
        #expect(!model.showReason)
    }

    @Test func reasonToggleNeedsAReason() {
        let (model, _) = make(.init(goal: goal))
        model.toggleReason()
        #expect(!model.showReason)
    }

    @Test func liveUpdateKeepsWhatTheUserTyped() {
        let (model, _) = make()
        model.query = "pause"
        model.update(.init(suggestion: routine))
        #expect(model.query == "pause")
        #expect(model.isTyping)
    }

    @Test func presentClearsTheQueryAndBumpsThePresentation() {
        let (model, _) = make()
        let first = model.presentation
        model.query = "x"
        model.present(.init())
        #expect(model.query.isEmpty)
        #expect(model.presentation == first + 1)
    }

    @Test func openAppHandsOffAndCloses() {
        let (model, spy) = make()
        model.openApp()
        #expect(spy.intents == [.openApp])
        #expect(spy.closes == 1)
    }

    @Test func heightGrowsOnlyByTheRow() {
        let (quiet, _) = make()
        #expect(quiet.contentHeight(input: 56, item: 60) == 56)
        let (offering, _) = make(.init(suggestion: routine))
        #expect(offering.contentHeight(input: 56, item: 60) == 116)
    }
}
