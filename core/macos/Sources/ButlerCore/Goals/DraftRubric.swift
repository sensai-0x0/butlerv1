import Foundation

/// Offline quality score for drafted documents (guided-goals G8.3). Deterministic, so it can gate
/// changes to prompts, adapters, or blueprints. Each criterion is 0...1; `overall` is their mean.
public struct DraftScore: Equatable, Sendable {
    /// Share of the document's sections that have non-empty text.
    public let completeness: Double
    /// Share of sections whose provenance marks them as drafts (never claiming to be the user's).
    public let provenanceCoverage: Double
    /// Share of figures in the draft that appear in the request's facts or sources.
    public let groundedFigures: Double
    /// Figures in the draft that came from nowhere.
    public let inventedFigures: [String]

    public var overall: Double { (completeness + provenanceCoverage + groundedFigures) / 3 }
}

public enum DraftRubric {
    /// Default pass mark for the offline eval.
    public static let passMark = 0.9
    /// A drop larger than this against the previous run is a regression.
    public static let regressionTolerance = 0.05

    public static func score(
        _ sections: [DocumentSection], spec: GoalBlueprint.DocumentSpec, request: CapabilityRequest
    ) -> DraftScore {
        let byID = Dictionary(sections.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let present = spec.sections.filter { isSubstantive(byID[$0.id]?.text, title: $0.title) }
        let completeness = spec.sections.isEmpty ? 1 : Double(present.count) / Double(spec.sections.count)
        let drafted = sections.filter { $0.provenance == .modelEstimate || $0.provenance == .recommendation }
        let provenance = sections.isEmpty ? 0 : Double(drafted.count) / Double(sections.count)

        let known = Set(figures(in: (request.answers.map(\.text) + request.sources.flatMap { $0.sections.map(\.text) })
            .joined(separator: " ")))
        let used = figures(in: sections.map(\.text).joined(separator: " "))
        let invented = used.filter { !known.contains($0) }
        let grounded = used.isEmpty ? 1 : Double(used.count - invented.count) / Double(used.count)
        return DraftScore(completeness: completeness, provenanceCoverage: provenance,
                          groundedFigures: grounded, inventedFigures: Array(Set(invented)).sorted())
    }

    /// Words needed beyond the heading for a section to count as written; a heading echo or a
    /// dangling "include:" is not a section.
    public static let minimumWords = 4

    static func isSubstantive(_ text: String?, title: String) -> Bool {
        guard let text else { return false }
        let body = text.split(separator: "\n").filter { !GoalPrompts.isHeadingEcho(String($0), of: title) }
            .joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard !body.hasSuffix(":") else { return false } // an introduction with nothing after it
        return body.split(whereSeparator: \.isWhitespace).count >= minimumWords
    }

    /// Numbers with at least two digits (years, prices, counts), normalised ("1,500" → "1500").
    static func figures(in text: String) -> [String] {
        var results: [String] = []
        var current = ""
        func flush() {
            let digits = current.filter(\.isNumber)
            if digits.count >= 2, let number = Decimal(string: current.replacingOccurrences(of: ",", with: "")) {
                results.append("\(number)")
            }
            current = ""
        }
        for ch in text {
            if ch.isNumber || ((ch == "," || ch == ".") && !current.isEmpty) {
                current.append(ch)
            } else {
                flush()
            }
        }
        flush()
        return results.map { $0.hasSuffix(".") ? String($0.dropLast()) : $0 }
    }

    /// True when `current` falls more than `regressionTolerance` below `previous`.
    public static func isRegression(current: Double, previous: Double) -> Bool {
        previous - current > regressionTolerance
    }
}
