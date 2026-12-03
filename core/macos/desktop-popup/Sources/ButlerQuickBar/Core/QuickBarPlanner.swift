import ButlerCore
import Foundation

/// Pure rules for the bar: which single item to show, and how typed text maps to actions.
public enum QuickBarPlanner {
    /// One item at a time: paused, then a suggestion, then a goal decision, then the learning prompt.
    public static func item(for context: QuickBarContext, snoozed: Set<String>) -> QuickBarItem? {
        let candidates = [paused(context), suggestion(context), goal(context), learning(context)]
        return candidates.compactMap { $0 }.first { !snoozed.contains($0.id) }
    }

    /// Commands ranked by how well they match, then "Ask in Butler" as the last resort.
    public static func results(query rawQuery: String, context: QuickBarContext) -> [QuickBarResult] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        let needle = query.lowercased()
        let ranked = commands(for: context)
            .enumerated()
            .map { index, command in (command, score(command, needle), index) }
            .filter { $0.1 > 0 }
            .sorted { ($0.1, -$0.2) > ($1.1, -$1.2) }
            .map { command, _, _ in
                QuickBarResult(id: command.id, title: command.title, detail: command.detail,
                               actionLabel: ButlerCopy.quickbarRun, intent: command.intent)
            }
        let ask = QuickBarResult(id: "ask", title: ButlerCopy.quickbarAskTitle(query: query),
                                 detail: ButlerCopy.quickbarAskDetail, actionLabel: ButlerCopy.quickbarAsk,
                                 intent: .ask(query))
        return ranked + [ask]
    }

    // MARK: Items

    private static func paused(_ context: QuickBarContext) -> QuickBarItem? {
        guard context.paused else { return nil }
        return QuickBarItem(
            id: "paused", kind: .paused,
            title: ButlerCopy.quickbarPausedTitle, detail: ButlerCopy.quickbarPausedDetail, reason: nil,
            primary: QuickBarAction(id: "resume", label: ButlerCopy.quickbarResume, role: .primary, intent: .setPaused(false)),
            dismiss: nil
        )
    }

    private static func suggestion(_ context: QuickBarContext) -> QuickBarItem? {
        guard let suggestion = context.suggestion else { return nil }
        return QuickBarItem(
            id: "suggestion:\(suggestion.id)", kind: .suggestion,
            title: suggestion.title, detail: suggestion.detail, reason: suggestion.reason,
            primary: QuickBarAction(id: "open", label: ButlerCopy.quickbarOpen, role: .primary,
                                    intent: .openSuggestion(suggestion.id)),
            dismiss: QuickBarAction(id: "not-now", label: ButlerCopy.quickbarNotNow, role: .dismiss,
                                    intent: .dismissSuggestion(suggestion.id))
        )
    }

    private static func goal(_ context: QuickBarContext) -> QuickBarItem? {
        guard let goal = context.goal else { return nil }
        return QuickBarItem(
            id: "goal:\(goal.id)", kind: .goal,
            title: ButlerCopy.quickbarGoalTitle, detail: goal.text, reason: nil,
            primary: QuickBarAction(id: "continue", label: ButlerCopy.quickbarGoalContinue, role: .primary,
                                    intent: .openGoal(goal.id)),
            dismiss: QuickBarAction(id: "not-now", label: ButlerCopy.quickbarNotNow, role: .dismiss, intent: nil)
        )
    }

    private static func learning(_ context: QuickBarContext) -> QuickBarItem? {
        guard !context.learningEnabled, !context.learningPromptDismissed else { return nil }
        return QuickBarItem(
            id: "learning", kind: .learning,
            title: ButlerCopy.quickbarLearningTitle, detail: ButlerCopy.quickbarLearningDetail,
            reason: ButlerCopy.quickbarLearningReason,
            primary: QuickBarAction(id: "turn-on", label: ButlerCopy.quickbarLearningTurnOn, role: .primary,
                                    intent: .enableLearning),
            dismiss: QuickBarAction(id: "not-now", label: ButlerCopy.quickbarNotNow, role: .dismiss,
                                    intent: .dismissLearningPrompt)
        )
    }

    // MARK: Commands

    struct Command {
        let id: String
        let title: String
        let detail: String
        let keywords: [String]
        let intent: QuickBarIntent
    }

    static func commands(for context: QuickBarContext) -> [Command] {
        let pause = context.paused
            ? Command(id: "resume", title: ButlerCopy.quickbarCmdResume, detail: ButlerCopy.quickbarCmdResumeDetail,
                      keywords: ["resume", "start", "unpause", "on"], intent: .setPaused(false))
            : Command(id: "pause", title: ButlerCopy.quickbarCmdPause, detail: ButlerCopy.quickbarCmdPauseDetail,
                      keywords: ["pause", "stop", "quiet", "off", "mute"], intent: .setPaused(true))
        return [
            pause,
            Command(id: "routines", title: ButlerCopy.quickbarCmdRoutines, detail: ButlerCopy.quickbarCmdRoutinesDetail,
                    keywords: ["routines", "history", "runs"], intent: .openSection(.routines)),
            Command(id: "goals", title: ButlerCopy.quickbarCmdGoals, detail: ButlerCopy.quickbarCmdGoalsDetail,
                    keywords: ["goals", "plan", "document", "blueprint"], intent: .openSection(.goals)),
            Command(id: "privacy", title: ButlerCopy.quickbarCmdPrivacy, detail: ButlerCopy.quickbarCmdPrivacyDetail,
                    keywords: ["privacy", "learning", "consent", "delete", "forget"], intent: .openSection(.privacy)),
            Command(id: "settings", title: ButlerCopy.quickbarCmdSettings, detail: ButlerCopy.quickbarCmdSettingsDetail,
                    keywords: ["settings", "preferences", "shortcut", "hotkey"], intent: .openSection(.settings)),
            Command(id: "open-app", title: ButlerCopy.quickbarOpenApp, detail: ButlerCopy.quickbarCmdOpenAppDetail,
                    keywords: ["open", "app", "window", "studio"], intent: .openApp)
        ]
    }

    /// 3 title prefix, 2 word or keyword prefix, 1 substring, 0 no match.
    static func score(_ command: Command, _ needle: String) -> Int {
        let title = command.title.lowercased()
        if title.hasPrefix(needle) { return 3 }
        let words = title.split(separator: " ").map(String.init) + command.keywords
        if words.contains(where: { $0.hasPrefix(needle) }) { return 2 }
        return title.contains(needle) ? 1 : 0
    }
}
