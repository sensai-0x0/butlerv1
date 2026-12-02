import Foundation

/// Discovery questions and answer validation (guided-goals G2.3).
public enum GoalDiscovery {
    public static let maxTextLength = 2_000
    public static let maxLongTextLength = 8_000

    public enum AnswerError: Error, Equatable, Sendable {
        case unknownQuestion(String)
        case empty
        case tooLong(max: Int)
        case notAChoice
        case notANumber
        case notADate
        case modelCannotAnswer
    }

    public enum Status: Equatable, Sendable {
        case unanswered
        case answered(Provenance)
        case deferred
    }

    public struct Item: Equatable, Sendable, Identifiable {
        public let question: GoalBlueprint.Question
        public let value: GoalValue?
        public var id: String { question.id }

        public var status: Status {
            guard let value else { return .unanswered }
            return value.provenance == .deferred ? .deferred : .answered(value.provenance)
        }
    }

    /// Every question with its current value, in blueprint order.
    public static func items(for blueprint: GoalBlueprint, answers: [String: GoalValue]) -> [Item] {
        blueprint.discovery.map { Item(question: $0, value: answers[$0.id]) }
    }

    /// Required questions without a confirmed or assumed answer. A plan cannot be proposed until empty.
    public static func missingRequired(_ blueprint: GoalBlueprint, answers: [String: GoalValue]) -> [String] {
        blueprint.discovery.filter { $0.required && answers[$0.id]?.satisfiesRequirement != true }.map(\.id)
    }

    /// Questions answered with an assumption the user has not confirmed yet.
    public static func unconfirmedAssumptions(_ blueprint: GoalBlueprint, answers: [String: GoalValue]) -> [String] {
        blueprint.discovery.filter { answers[$0.id]?.provenance == .assumed }.map(\.id)
    }

    /// Validates and normalises an answer. Deferred answers carry no text and are always valid.
    /// Discovery answers come from the user: a model may not answer them directly.
    public static func validate(
        _ text: String?, provenance: Provenance, for questionID: String, in blueprint: GoalBlueprint
    ) -> Result<String?, AnswerError> {
        guard let question = blueprint.question(questionID) else { return .failure(.unknownQuestion(questionID)) }
        if provenance == .deferred { return .success(nil) }
        if provenance == .modelEstimate || provenance == .recommendation { return .failure(.modelCannotAnswer) }
        let trimmed = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.empty) }
        let limit = question.kind == .longText ? maxLongTextLength : maxTextLength
        guard trimmed.count <= limit else { return .failure(.tooLong(max: limit)) }
        switch question.kind {
        case .choice:
            return (question.choices ?? []).contains(trimmed) ? .success(trimmed) : .failure(.notAChoice)
        case .number, .currency:
            return normalisedNumber(trimmed).map { .success($0) } ?? .failure(.notANumber)
        case .date:
            return isISODate(trimmed) ? .success(trimmed) : .failure(.notADate)
        case .text, .longText:
            return .success(trimmed)
        }
    }

    /// Accepts "1,500", "$1500.50", "-3"; returns the plain decimal string.
    static func normalisedNumber(_ text: String) -> String? {
        let stripped = text.replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "$ "))
        guard !stripped.isEmpty, Decimal(string: stripped, locale: Locale(identifier: "en_US_POSIX")) != nil,
              stripped.allSatisfy({ $0.isNumber || $0 == "." || $0 == "-" })
        else { return nil }
        return stripped
    }

    /// `YYYY-MM-DD` that is a real calendar date.
    static func isISODate(_ text: String) -> Bool {
        let parts = text.split(separator: "-")
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2])
        else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let components = DateComponents(year: year, month: month, day: day)
        guard let date = calendar.date(from: components) else { return false }
        let back = calendar.dateComponents([.year, .month, .day], from: date)
        return back.year == year && back.month == month && back.day == day
    }
}
