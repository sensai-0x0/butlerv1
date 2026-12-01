import Foundation

/// Which level of the context hierarchy decided the task (docs/butler-uiux.md "Context hierarchy").
public enum IntentLevel: Int, Comparable, Sendable {
    case explicitIntent = 1
    case activeSurface = 2
    case contentSemantics = 3
    case taskPattern = 4

    public static func < (lhs: IntentLevel, rhs: IntentLevel) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Level 5: environmental constraints. These can only lower confidence or block.
public enum EnvironmentConstraint: Equatable, Hashable, Sendable {
    case offline
    case appUnsupported
    case permissionMissing
    case sensitiveContent

    var penalty: Double {
        switch self {
        case .offline: return 0.10
        case .appUnsupported: return 0.15
        case .permissionMissing, .sensitiveContent: return 1
        }
    }

    var blocks: Bool { self == .permissionMissing || self == .sensitiveContent }
}

public struct ContextEvidence: Equatable, Sendable {
    public var explicitIntent: ContextObject.LikelyTask?
    public var activeSurface: ContextObject.LikelyTask?
    public var contentSemantics: ContextObject.LikelyTask?
    public var taskPattern: ContextObject.LikelyTask?
    public var constraints: Set<EnvironmentConstraint>

    public init(
        explicitIntent: ContextObject.LikelyTask? = nil,
        activeSurface: ContextObject.LikelyTask? = nil,
        contentSemantics: ContextObject.LikelyTask? = nil,
        taskPattern: ContextObject.LikelyTask? = nil,
        constraints: Set<EnvironmentConstraint> = []
    ) {
        self.explicitIntent = explicitIntent
        self.activeSurface = activeSurface
        self.contentSemantics = contentSemantics
        self.taskPattern = taskPattern
        self.constraints = constraints
    }
}

public struct ResolvedIntent: Equatable, Sendable {
    public var task: ContextObject.LikelyTask?
    public var decidedBy: IntentLevel?
    /// Amount to subtract from confidence (level 5 never adds).
    public var penalty: Double
    public var blocked: Bool
}

/// Resolves the likely task in the spec's priority order, stopping at the first level that
/// determines it. Constraints are applied last and can only lower confidence or block.
public enum ContextHierarchy {
    public static func resolve(_ evidence: ContextEvidence) -> ResolvedIntent {
        let ordered: [(IntentLevel, ContextObject.LikelyTask?)] = [
            (.explicitIntent, evidence.explicitIntent),
            (.activeSurface, evidence.activeSurface),
            (.contentSemantics, evidence.contentSemantics),
            (.taskPattern, evidence.taskPattern)
        ]
        let decided = ordered.first { $0.1 != nil && $0.1 != .unknown }
        let penalty = min(1, evidence.constraints.reduce(0) { $0 + $1.penalty })
        return ResolvedIntent(
            task: decided?.1,
            decidedBy: decided?.0,
            penalty: penalty,
            blocked: evidence.constraints.contains { $0.blocks }
        )
    }

    /// Level 3 heuristics over the selected text only. Cheap and explainable on purpose.
    public static func semantics(of text: String, editable: Bool) -> ContextObject.LikelyTask? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = trimmed.split(whereSeparator: \.isNewline)
        let words = trimmed.split(whereSeparator: \.isWhitespace).count
        let lower = trimmed.lowercased()
        let greetings = ["hi ", "hello", "dear ", "thanks for", "thank you for"]
        if editable, greetings.contains(where: lower.hasPrefix) { return .emailReply }
        let bulletLines = lines.filter { $0.hasPrefix("- ") || $0.hasPrefix("• ") || $0.hasPrefix("* ") }.count
        if lines.count >= 3, bulletLines * 2 >= lines.count { return .organize }
        if !editable, words >= 120 { return .summarize }
        if editable, words >= 8 { return .rewrite }
        return nil
    }
}
