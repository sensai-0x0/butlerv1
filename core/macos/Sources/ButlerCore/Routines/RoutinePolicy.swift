import Foundation

/// Rules for when a routine may be offered and when it must be re-confirmed (task-uiux 6.3).
public enum RoutinePolicy {
    /// How long after its scheduled time a routine is still offered.
    public static let scheduleWindowMinutes = 10

    /// Offered only after the user completed it manually at least once.
    public static func canOffer(_ routine: Routine) -> Bool {
        routine.manualCompletions >= 1 && !routine.steps.isEmpty
    }

    /// First run, or any change in scope since the last approval.
    public static func needsConfirmation(_ routine: Routine) -> Bool {
        routine.confirmedScopeHash != routine.scope.hash
    }

    public static func requiresEventControl(_ routine: Routine) -> Bool {
        routine.steps.contains { $0.operatesOtherApp }
    }

    /// Records the user's approval of the current scope.
    public static func confirmed(_ routine: Routine) -> Routine {
        var copy = routine
        copy.confirmedScopeHash = routine.scope.hash
        return copy
    }

    public static func recordRun(_ routine: Routine, atMs: Int64) -> Routine {
        var copy = routine
        copy.lastRunAtMs = atMs
        return copy
    }

    /// Builds a routine from a palette plan the user just completed by hand.
    public static func fromCompletedPlan(
        _ plan: PalettePlan,
        name: String,
        app: (bundleID: String, name: String)?,
        nowMs: Int64
    ) -> Routine {
        let steps: [RoutineStep] = plan.steps.map { step in
            switch step {
            case let .assist(action): return .assist(action)
            case .replaceSelection: return .replaceSelection
            case let .saveNote(title): return .saveNote(title: title)
            }
        }
        return Routine(
            name: name,
            trigger: app.map { .app(bundleID: $0.bundleID, name: $0.name) } ?? .manual,
            steps: steps,
            manualCompletions: 1,
            createdAtMs: nowMs
        )
    }

    /// The routine to suggest right now, if any: an app-triggered routine for the frontmost
    /// app, or a scheduled one whose time passed within the window and hasn't run today.
    public static func suggestion(
        from routines: [Routine],
        frontmostBundleID: String?,
        now: Date,
        calendar: Calendar = .current,
        dismissedIDs: Set<String> = []
    ) -> Routine? {
        let eligible = routines.filter { canOffer($0) && !dismissedIDs.contains($0.id) }
        if let bundleID = frontmostBundleID,
           let match = eligible.first(where: { $0.trigger == .app(bundleID: bundleID, name: appName($0.trigger)) }) {
            return match
        }
        return eligible.first { isDue($0, now: now, calendar: calendar) }
    }

    static func isDue(_ routine: Routine, now: Date, calendar: Calendar) -> Bool {
        guard let schedule = routine.schedule,
              let due = calendar.date(bySettingHour: schedule.hour, minute: schedule.minute, second: 0, of: now) else { return false }
        let minutesSince = now.timeIntervalSince(due) / 60
        guard minutesSince >= 0, minutesSince <= Double(scheduleWindowMinutes) else { return false }
        if let last = routine.lastRunAtMs {
            let lastDate = Date(timeIntervalSince1970: TimeInterval(last) / 1000)
            if calendar.isDate(lastDate, inSameDayAs: now) { return false }
        }
        return true
    }

    private static func appName(_ trigger: RoutineTrigger) -> String {
        if case let .app(_, name) = trigger { return name }
        return ""
    }
}

/// How long Butler keeps its history of applied changes (spec Phase 3 "granular retention").
public enum HistoryRetention: String, CaseIterable, Codable, Sendable {
    case sessionOnly, sevenDays, thirtyDays

    public var title: String {
        switch self {
        case .sessionOnly: return "Until Butler quits"
        case .sevenDays: return "7 days"
        case .thirtyDays: return "30 days"
        }
    }

    public var days: Int? {
        switch self {
        case .sessionOnly: return nil
        case .sevenDays: return 7
        case .thirtyDays: return 30
        }
    }
}

/// Persisted history record. Never contains the text itself, only what happened where.
public struct HistoryEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var atMs: Int64
    public var app: String
    public var summary: String

    public init(id: String = UUID().uuidString, atMs: Int64, app: String, summary: String) {
        self.id = id
        self.atMs = atMs
        self.app = app
        self.summary = summary
    }

    /// Keeps entries inside the retention window; session-only keeps nothing on disk.
    public static func prune(_ entries: [HistoryEntry], retention: HistoryRetention, nowMs: Int64) -> [HistoryEntry] {
        guard let days = retention.days else { return [] }
        let cutoff = nowMs - Int64(days) * 86_400_000
        return entries.filter { $0.atMs >= cutoff }
    }
}
