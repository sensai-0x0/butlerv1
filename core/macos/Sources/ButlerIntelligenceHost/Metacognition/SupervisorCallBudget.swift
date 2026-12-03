import Foundation

/// Butler's own cap on the Supervisor's model calls (`host.model.generate`), per UTC day.
///
/// The Supervisor keeps the same budget (`superviseCallsPerDay` in policy.json, whose hash Butler pins), but Swift is
/// the authority and does not rely on it: a Supervisor that miscounts or misbehaves is refused here. A call is
/// counted before it is made, so a failed or timed-out call still spends budget, like the Supervisor's own count.
/// The count survives a relaunch through `UserDefaults`.
public actor SupervisorCallBudget {
    /// policy.json `budgets.superviseCallsPerDay`; a test pins the two together.
    public static let callsPerDay = 20
    static let dayKey = "butler.supervisor.callBudget.day"
    static let countKey = "butler.supervisor.callBudget.count"

    private let limit: Int
    private let now: @Sendable () -> Date
    private let defaults: UserDefaults?
    private var day: String
    private var count: Int

    /// Where the count lives: in memory only (tests), the app's defaults, or a named suite.
    public enum Persistence: Sendable {
        case memory, standard
        case suite(String)
    }

    public init(limit: Int = SupervisorCallBudget.callsPerDay, persistence: Persistence = .memory,
                now: @escaping @Sendable () -> Date = Date.init) {
        self.limit = limit
        self.now = now
        let defaults: UserDefaults? = switch persistence {
        case .memory: nil
        case .standard: .standard
        case .suite(let name): UserDefaults(suiteName: name)
        }
        self.defaults = defaults
        day = defaults?.string(forKey: Self.dayKey) ?? ""
        count = defaults?.integer(forKey: Self.countKey) ?? 0
    }

    /// Counts one call and returns true, or returns false when today's calls are used up.
    public func spend() -> Bool {
        let today = Self.utcDay(now())
        if today != day {
            day = today
            count = 0
        }
        guard count < limit else { return false }
        count += 1
        defaults?.set(day, forKey: Self.dayKey)
        defaults?.set(count, forKey: Self.countKey)
        return true
    }

    public var spentToday: Int {
        Self.utcDay(now()) == day ? count : 0
    }

    static func utcDay(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
