import Foundation

/// What the bar knows when it opens. The host builds it from live state (or a DEBUG fixture);
/// the bar never reads stores itself.
public struct QuickBarContext: Equatable, Sendable {
    public struct Suggestion: Equatable, Sendable {
        public let id: String
        public let title: String
        public let detail: String
        public let reason: String?

        public init(id: String, title: String, detail: String, reason: String?) {
            self.id = id
            self.title = title
            self.detail = detail
            self.reason = reason
        }
    }

    public struct GoalCue: Equatable, Sendable {
        public let id: String
        public let text: String

        public init(id: String, text: String) {
            self.id = id
            self.text = text
        }
    }

    public var paused: Bool
    public var suggestion: Suggestion?
    public var goal: GoalCue?
    public var learningEnabled: Bool
    public var learningPromptDismissed: Bool

    public init(paused: Bool = false, suggestion: Suggestion? = nil, goal: GoalCue? = nil,
                learningEnabled: Bool = true, learningPromptDismissed: Bool = false) {
        self.paused = paused
        self.suggestion = suggestion
        self.goal = goal
        self.learningEnabled = learningEnabled
        self.learningPromptDismissed = learningPromptDismissed
    }
}

/// Places in the full app the bar can hand off to.
public enum QuickBarSection: String, Sendable {
    case routines, goals, privacy, settings
}

/// Everything the bar can ask the host to do. The host is the only one that acts.
public enum QuickBarIntent: Equatable, Sendable {
    case setPaused(Bool)
    case openSuggestion(String)
    case dismissSuggestion(String)
    case openGoal(String)
    case enableLearning
    case dismissLearningPrompt
    case openSection(QuickBarSection)
    case openApp
    case ask(String)
}

public struct QuickBarAction: Equatable, Identifiable, Sendable {
    public enum Role: Sendable { case primary, dismiss }

    public let id: String
    public let label: String
    public let role: Role
    /// `nil` for a dismissal that only hides the item for this session.
    public let intent: QuickBarIntent?
}

/// The single most timely thing the bar shows under the input.
public struct QuickBarItem: Equatable, Identifiable, Sendable {
    public enum Kind: Sendable { case paused, suggestion, goal, learning }

    public let id: String
    public let kind: Kind
    public let title: String
    public let detail: String
    public let reason: String?
    public let primary: QuickBarAction
    public let dismiss: QuickBarAction?
}

/// One match for what the user typed.
public struct QuickBarResult: Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let detail: String
    public let actionLabel: String
    public let intent: QuickBarIntent
}

/// How the presence mark draws itself in the bar.
public enum QuickBarPresence: Sendable {
    case idle, offering, paused
}
