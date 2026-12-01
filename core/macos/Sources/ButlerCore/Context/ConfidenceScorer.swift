import Foundation

/// Observable facts about a context that raise or lower confidence (task-uiux 4.3).
/// Deliberately simple and explainable: no model call decides whether Butler appears.
public struct ContextSignals: Equatable, Sendable {
    public var appSupported: Bool
    public var editable: Bool
    public var hasSelection: Bool
    public var selectionWords: Int
    public var knownTask: Bool
    public var explicitIntent: Bool
    public var offline: Bool

    public init(
        appSupported: Bool = false,
        editable: Bool = false,
        hasSelection: Bool = false,
        selectionWords: Int = 0,
        knownTask: Bool = false,
        explicitIntent: Bool = false,
        offline: Bool = false
    ) {
        self.appSupported = appSupported
        self.editable = editable
        self.hasSelection = hasSelection
        self.selectionWords = selectionWords
        self.knownTask = knownTask
        self.explicitIntent = explicitIntent
        self.offline = offline
    }
}

public struct ConfidenceScore: Equatable, Sendable {
    public var value: Double
    public var reasons: [String]

    public var band: ConfidenceBand { ConfidenceBand(value) }
    /// Short human rationale for the card's caption line.
    public var rationale: String { reasons.joined(separator: ", ") }
}

public struct ConfidenceScorer: Sendable {
    /// Documented weights. They sum to 1.0 when every positive signal is present.
    public enum Weight {
        public static let appSupported = 0.30
        public static let hasSelection = 0.30
        public static let editable = 0.15
        public static let knownTask = 0.15
        public static let explicitIntent = 0.10
        /// Selections of one or two words are usually accidental (double-clicks).
        public static let tinySelectionPenalty = 0.20
        /// Environmental constraints can only lower confidence.
        public static let offlinePenalty = 0.10
    }

    public init() {}

    public func score(_ s: ContextSignals, app: String) -> ConfidenceScore {
        var value = 0.0
        var reasons: [String] = []
        if s.hasSelection {
            value += Weight.hasSelection
            reasons.append("Selected text in \(app)")
        }
        if s.appSupported { value += Weight.appSupported }
        if s.editable {
            value += Weight.editable
            reasons.append("editable")
        }
        if s.knownTask { value += Weight.knownTask }
        if s.explicitIntent {
            value += Weight.explicitIntent
            reasons.append("you asked")
        }
        if s.hasSelection, s.selectionWords < 3 { value -= Weight.tinySelectionPenalty }
        if s.offline { value -= Weight.offlinePenalty }
        let clamped = (min(1, max(0, value)) * 100).rounded() / 100
        return ConfidenceScore(value: clamped, reasons: reasons.isEmpty ? ["\(app)"] : reasons)
    }
}
