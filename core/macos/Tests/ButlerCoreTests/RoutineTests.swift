import ButlerCore
import Foundation
import Testing

private let mail = (bundleID: "com.apple.mail", name: "Mail")

private func routine(steps: [RoutineStep] = [.assist(.extract), .saveNote(title: "Key points from Mail")],
                     completions: Int = 1, schedule: RoutineSchedule? = nil) -> Routine {
    Routine(id: "r1", name: "Inbox digest", trigger: .app(bundleID: mail.bundleID, name: mail.name),
            steps: steps, schedule: schedule, manualCompletions: completions, createdAtMs: 0)
}

@Suite("Routines (task-uiux 6.3, 5.2)")
struct RoutineTests {
    @Test("routines are offered only after a manual completion")
    func manualFirst() {
        #expect(!RoutinePolicy.canOffer(routine(completions: 0)))
        #expect(RoutinePolicy.canOffer(routine()))
        #expect(!RoutinePolicy.canOffer(routine(steps: [])))
    }

    @Test("first run needs confirmation, then only scope changes do")
    func scopeConfirmation() {
        let fresh = routine()
        #expect(RoutinePolicy.needsConfirmation(fresh))
        let approved = RoutinePolicy.confirmed(fresh)
        #expect(!RoutinePolicy.needsConfirmation(approved))

        var renamed = approved
        renamed.name = "Morning digest"
        #expect(!RoutinePolicy.needsConfirmation(renamed), "renaming does not change scope")

        var widened = approved
        widened.steps.append(.openApp(bundleID: "com.apple.Notes", name: "Notes"))
        #expect(RoutinePolicy.needsConfirmation(widened), "adding an app forces re-confirmation")
    }

    @Test("scope lists apps, fields and actions exactly")
    func scopeContents() {
        let scope = routine(steps: [.openURL("https://linear.app/team"), .assist(.improve), .replaceSelection]).scope
        #expect(scope.apps == ["Mail", "linear.app"])
        #expect(scope.fields == ["Selected text"])
        #expect(scope.actions.count == 3)
        #expect(scope.hash.count == 64)
    }

    @Test("only edits inside other apps need event-control consent")
    func eventControl() {
        #expect(!RoutinePolicy.requiresEventControl(routine()))
        #expect(RoutinePolicy.requiresEventControl(routine(steps: [.assist(.improve), .replaceSelection])))
    }

    @Test("a completed palette plan becomes a routine with one manual completion")
    func fromPlan() {
        let plan = PalettePlan(steps: [.assist(.extract), .saveNote(title: "Key points")], scope: "this selection in Mail")
        let r = RoutinePolicy.fromCompletedPlan(plan, name: "Digest", app: mail, nowMs: 5)
        #expect(r.manualCompletions == 1)
        #expect(r.steps == [.assist(.extract), .saveNote(title: "Key points")])
        #expect(r.trigger == .app(bundleID: "com.apple.mail", name: "Mail"))
        #expect(RoutinePolicy.needsConfirmation(r))
    }

    @Test("suggestions follow the frontmost app, then due schedules, never dismissed ones")
    func suggestions() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let nine = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 9, minute: 5)))
        let byApp = routine()
        #expect(RoutinePolicy.suggestion(from: [byApp], frontmostBundleID: "com.apple.mail", now: nine, calendar: calendar) == byApp)
        #expect(RoutinePolicy.suggestion(from: [byApp], frontmostBundleID: "com.apple.mail", now: nine, calendar: calendar,
                                         dismissedIDs: ["r1"]) == nil)

        var scheduled = routine(schedule: RoutineSchedule(hour: 9, minute: 0))
        scheduled.trigger = .manual
        #expect(RoutinePolicy.suggestion(from: [scheduled], frontmostBundleID: nil, now: nine, calendar: calendar) == scheduled)
        let late = nine.addingTimeInterval(30 * 60)
        #expect(RoutinePolicy.suggestion(from: [scheduled], frontmostBundleID: nil, now: late, calendar: calendar) == nil)
        let ranToday = RoutinePolicy.recordRun(scheduled, atMs: Int64(nine.addingTimeInterval(-60).timeIntervalSince1970 * 1000))
        #expect(RoutinePolicy.suggestion(from: [ranToday], frontmostBundleID: nil, now: nine, calendar: calendar) == nil)
    }

    @Test("routines round-trip through JSON")
    func codable() throws {
        let r = RoutinePolicy.confirmed(routine(steps: [.openApp(bundleID: "a", name: "A"), .openURL("https://x.y"), .replaceSelection]))
        let decoded = try JSONDecoder().decode(Routine.self, from: JSONEncoder().encode(r))
        #expect(decoded == r)
    }

    @Test("history retention prunes by window and keeps nothing for session-only")
    func retention() {
        let now: Int64 = 100 * 86_400_000
        let entries = [
            HistoryEntry(id: "new", atMs: now - 86_400_000, app: "Mail", summary: "Replaced selection"),
            HistoryEntry(id: "old", atMs: now - 10 * 86_400_000, app: "Mail", summary: "Replaced selection")
        ]
        #expect(HistoryEntry.prune(entries, retention: .sevenDays, nowMs: now).map(\.id) == ["new"])
        #expect(HistoryEntry.prune(entries, retention: .thirtyDays, nowMs: now).count == 2)
        #expect(HistoryEntry.prune(entries, retention: .sessionOnly, nowMs: now).isEmpty)
    }
}
