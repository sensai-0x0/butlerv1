import ButlerCore
import ButlerQuickBar
import Foundation

/// Maps Butler's live state to what the bar shows. Pure, so the mapping is testable without AppKit.
enum QuickBarContextBuilder {
    /// The `Butler · 1` next-step candidate, reduced to what the bar displays.
    struct CandidateCue: Equatable {
        let id: String
        let summary: String
        let reason: String
    }

    /// A saved routine Butler would offer right now.
    struct RoutineCue: Equatable {
        let id: String
        let name: String
        let stepCount: Int
        let completions: Int
    }

    enum Target: Equatable {
        case candidate(String)
        case routine(String)
    }

    private static let candidatePrefix = "candidate:"
    private static let routinePrefix = "routine:"

    static func context(paused: Bool, candidate: CandidateCue?, routine: RoutineCue?,
                        goal: (goalID: String, text: String)?,
                        learningEnabled: Bool, learningPromptDismissed: Bool) -> QuickBarContext {
        QuickBarContext(
            paused: paused,
            suggestion: suggestion(candidate: candidate, routine: routine),
            goal: goal.map { QuickBarContext.GoalCue(id: $0.goalID, text: $0.text) },
            learningEnabled: learningEnabled,
            learningPromptDismissed: learningPromptDismissed
        )
    }

    /// Which live object a suggestion id refers to, or nil for anything unrecognised.
    static func target(of suggestionID: String) -> Target? {
        if suggestionID.hasPrefix(candidatePrefix) {
            let id = String(suggestionID.dropFirst(candidatePrefix.count))
            return id.isEmpty ? nil : .candidate(id)
        }
        if suggestionID.hasPrefix(routinePrefix) {
            let id = String(suggestionID.dropFirst(routinePrefix.count))
            return id.isEmpty ? nil : .routine(id)
        }
        return nil
    }

    /// The candidate is Butler's one next step, so it wins over a routine.
    private static func suggestion(candidate: CandidateCue?, routine: RoutineCue?) -> QuickBarContext.Suggestion? {
        if let candidate {
            return .init(id: candidatePrefix + candidate.id, title: candidate.summary,
                         detail: ButlerCopy.quickbarCandidateDetail, reason: candidate.reason)
        }
        if let routine {
            return .init(id: routinePrefix + routine.id,
                         title: ButlerCopy.quickbarRoutineTitle(name: routine.name),
                         detail: ButlerCopy.quickbarRoutineDetail(steps: "\(routine.stepCount)"),
                         reason: ButlerCopy.quickbarRoutineReason(count: "\(routine.completions)"))
        }
        return nil
    }
}

#if DEBUG
extension QuickBarContext {
    /// Design-review data, used when `BUTLER_QUICKBAR_FIXTURE=1` in a DEBUG build.
    static let fixture = QuickBarContextBuilder.context(
        paused: false,
        candidate: .init(id: "fixture", summary: "Open client.ts",
                         reason: "After you save orders.ts you open client.ts next: 5 of the last 6 times, over 4 days."),
        routine: nil,
        goal: (goalID: "fixture-goal", text: "Pilot plan, 2 decisions waiting"),
        learningEnabled: true,
        learningPromptDismissed: false
    )
}
#endif
