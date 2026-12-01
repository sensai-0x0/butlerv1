import ButlerCore
@testable import ButlerMacHostKit
import CryptoKit
import Foundation
import Testing

private struct FakeModel: AssistModelPort {
    var privacy: PrivacyStatus { .localOnly }
    func availability() async -> ModelAvailability { .available }
    func run(_ action: AssistAction, text: String) async throws -> String { text }
}

private func freshDefaults() -> UserDefaults {
    let name = "butler.routine.tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

private func makeStore() throws -> EncryptedStore {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("butler-routines-\(UUID().uuidString)")
    return try EncryptedStore(directoryURL: dir, encryptionKey: SymmetricKey(size: .bits256))
}

private func sampleRoutine(steps: [RoutineStep] = [.openURL("https://linear.app")]) -> Routine {
    Routine(name: "Morning triage", trigger: .manual, steps: steps, manualCompletions: 1, createdAtMs: 0)
}

@Suite("Routines host (task-uiux 6.3, 5.2, Phase 3 retention)")
@MainActor
struct RoutineHostTests {
    @Test("routines persist encrypted and reload")
    func persistence() async throws {
        let store = try makeStore()
        let library = RoutineLibrary(store: store, defaults: freshDefaults())
        let routine = sampleRoutine()
        await library.save(routine)
        let reloaded = RoutineLibrary(store: store, defaults: freshDefaults())
        await reloaded.load()
        #expect(reloaded.routines == [routine])
        await reloaded.delete(routine)
        #expect(try await store.listRoutines().isEmpty)
    }

    @Test("session-only retention never writes history to disk")
    func sessionOnlyHistory() async throws {
        let store = try makeStore()
        let defaults = freshDefaults()
        let library = RoutineLibrary(store: store, defaults: defaults)
        await library.setRetention(.sessionOnly)
        await library.record(app: "Mail", summary: "Replaced selection.")
        #expect(library.history.count == 1)
        #expect(try await store.listHistory().isEmpty)

        await library.setRetention(.sevenDays)
        await library.record(app: "Mail", summary: "Replaced selection.")
        #expect(try await store.listHistory().count == 1)
        await library.clearHistory()
        #expect(try await store.listHistory().isEmpty)
        #expect(library.history.isEmpty)
    }

    @Test("a first run asks to approve the scope before anything happens")
    func firstRunNeedsApproval() throws {
        let runner = try makeRunner()
        runner.start(sampleRoutine())
        guard case let .confirmScope(_, firstRun) = runner.phase else {
            Issue.record("expected scope confirmation, got \(runner.phase)"); return
        }
        #expect(firstRun)
    }

    @Test("an approved routine whose scope changed asks again")
    func changedScope() throws {
        let runner = try makeRunner()
        var routine = RoutinePolicy.confirmed(sampleRoutine())
        routine.steps.append(.openApp(bundleID: "com.apple.Notes", name: "Notes"))
        runner.start(routine)
        guard case let .confirmScope(_, firstRun) = runner.phase else {
            Issue.record("expected scope confirmation"); return
        }
        #expect(!firstRun)
    }

    @Test("editing another app needs event-control consent the first time")
    func eventControl() throws {
        let runner = try makeRunner()
        let routine = RoutinePolicy.confirmed(sampleRoutine(steps: [.assist(.improve), .replaceSelection]))
        runner.start(routine)
        #expect(runner.phase == .confirmEventControl(routine))
        runner.cancel()
        #expect(runner.phase == .idle)
    }

    @Test("suggestions are not shown while a selection is being offered or worked on")
    func suggestionDefersToSelection() throws {
        let assist = SelectionAssistController(
            permission: AccessibilityPermission(), policy: AppPolicy(defaults: freshDefaults()), model: FakeModel()
        )
        assist.setPaused(true)
        #expect(!assist.offerRoutine(label: "Run?", appName: "Mail", onOpen: {}, onDismiss: {}))
    }

    private func makeRunner() throws -> RoutineRunner {
        let assist = SelectionAssistController(
            permission: AccessibilityPermission(), policy: AppPolicy(defaults: freshDefaults()), model: FakeModel()
        )
        let library = RoutineLibrary(store: try makeStore(), defaults: freshDefaults())
        return RoutineRunner(library: library, assist: assist, notes: LocalMarkdownNotesConnector())
    }
}
