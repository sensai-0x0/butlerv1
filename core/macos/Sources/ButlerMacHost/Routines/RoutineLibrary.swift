import ButlerCore
import Combine
import Foundation
import os

private let routineLogger = Logger(subsystem: "com.metacogna.butler", category: "routines")

/// Persistence and history for routines (task-uiux 6.3) plus retention controls (Phase 3).
/// History entries record what happened and where, never the text itself.
@MainActor
public final class RoutineLibrary: ObservableObject {
    @Published public private(set) var routines: [Routine] = []
    @Published public private(set) var history: [HistoryEntry] = []
    /// Recordings received from Chrome (`workflow_draft`). Structural steps only.
    @Published public private(set) var chromeDrafts: [WorkflowDraft] = []
    @Published public private(set) var retention: HistoryRetention
    /// Suggestions the user dismissed this session.
    @Published public private(set) var dismissedIDs: Set<String> = []

    private static let retentionKey = "butler.history.retention"
    private static let eventControlKey = "butler.consent.eventControl"

    private let store: EncryptedStore
    private let clock: ClockPort
    private let defaults: UserDefaults

    public init(store: EncryptedStore, clock: ClockPort = SystemClock(), defaults: UserDefaults = .standard) {
        self.store = store
        self.clock = clock
        self.defaults = defaults
        self.retention = defaults.string(forKey: Self.retentionKey).flatMap(HistoryRetention.init(rawValue:)) ?? .sevenDays
    }

    public func load() async {
        do {
            routines = try await store.listRoutines()
            chromeDrafts = try await store.listWorkflowDrafts()
            try await enforceRetention()
            history = try await store.listHistory()
        } catch {
            routineLogger.error("Loading routines failed: \(String(describing: type(of: error)), privacy: .public)")
        }
    }

    public func save(_ routine: Routine) async {
        do {
            try await store.saveRoutine(routine, updatedAt: clock.iso8601Now())
            routines = [routine] + routines.filter { $0.id != routine.id }
            await audit("routine.saved", ButlerCopy.routineSaved(name: routine.name))
        } catch {
            routineLogger.error("Saving routine failed: \(String(describing: type(of: error)), privacy: .public)")
        }
    }

    public func delete(_ routine: Routine) async {
        do {
            try await store.deleteRoutine(id: routine.id)
            routines.removeAll { $0.id == routine.id }
            await audit("routine.deleted", ButlerCopy.routineDeleted(name: routine.name))
        } catch {
            routineLogger.error("Deleting routine failed: \(String(describing: type(of: error)), privacy: .public)")
        }
    }

    public func reloadChromeDrafts() async {
        chromeDrafts = (try? await store.listWorkflowDrafts()) ?? chromeDrafts
    }

    public func deleteChromeDraft(_ draft: WorkflowDraft) async {
        do {
            try await store.deleteWorkflowDraft(id: draft.draftId)
            chromeDrafts.removeAll { $0.draftId == draft.draftId }
            await audit("workflow_draft.deleted", "Deleted a recording from Chrome (\(draft.steps.count) steps)")
        } catch {
            routineLogger.error("Deleting workflow draft failed: \(String(describing: type(of: error)), privacy: .public)")
        }
    }

    public func dismissSuggestion(_ routine: Routine) {
        dismissedIDs.insert(routine.id)
    }

    /// Records an applied change or routine run. Session-only retention keeps it in memory only.
    public func record(app: String, summary: String) async {
        let entry = HistoryEntry(atMs: clock.nowMs(), app: app, summary: summary)
        history.insert(entry, at: 0)
        guard retention != .sessionOnly else { return }
        try? await store.appendHistory(entry)
    }

    public func setRetention(_ next: HistoryRetention) async {
        retention = next
        defaults.set(next.rawValue, forKey: Self.retentionKey)
        try? await enforceRetention()
        // Session-only keeps this session's entries in memory; windows prune what is shown too.
        if next != .sessionOnly {
            history = HistoryEntry.prune(history, retention: next, nowMs: clock.nowMs())
        }
    }

    public func clearHistory() async {
        history = []
        try? await store.pruneHistory(olderThanMs: nil)
        await audit("history.cleared", "User cleared Butler's change history")
    }

    // MARK: Event-control consent (task-uiux 5.2)

    public var hasEventControlConsent: Bool { defaults.bool(forKey: Self.eventControlKey) }

    public func grantEventControl() async {
        defaults.set(true, forKey: Self.eventControlKey)
        await audit("consent.event_control_granted", "User allowed Butler to edit other apps after approval")
    }

    // MARK: Private

    private func enforceRetention() async throws {
        let cutoff = retention.days.map { clock.nowMs() - Int64($0) * 86_400_000 }
        try await store.pruneHistory(olderThanMs: cutoff)
    }

    func audit(_ type: String, _ summary: String) async {
        try? await store.appendAuditEvent(AuditEvent(
            eventID: UUID().uuidString, timestamp: clock.iso8601Now(), eventType: type, actor: "user", summary: summary
        ))
    }
}
