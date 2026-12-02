import Foundation

/// What kind of work a goal task needs (ADR-0008, ADR-0009). Never an agent name; the router maps
/// a capability to whichever adapter is available, and every capability has a manual fallback.
public enum GoalCapability: String, Codable, CaseIterable, Sendable, Hashable {
    case userInput
    case questionnaire
    case templateFill
    case draftSection
    case summariseSources
    case reconcileDocuments
    case checklist
}

/// Swift mirror of `shared/schemas/GoalBlueprint.schema.json`. Load with `GoalBlueprintLoader`, which
/// enforces the closed shape, field limits, and the semantic rules; decoding alone is not validation.
public struct GoalBlueprint: Codable, Equatable, Sendable, Identifiable {
    public enum Category: String, Codable, CaseIterable, Sendable { case business, project, learning, operations }
    public enum QuestionKind: String, Codable, CaseIterable, Sendable { case text, longText, choice, number, currency, date }
    public enum DocumentKind: String, Codable, CaseIterable, Sendable { case markdown, table, checklist }
    public enum ReviewTopic: String, Codable, CaseIterable, Sendable { case tax, legal, insurance, finance }

    public struct Question: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var prompt: String
        public var help: String?
        public var kind: QuestionKind
        public var choices: [String]?
        public var required: Bool
    }

    public struct Section: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var title: String
        public var guidance: String?
    }

    public struct DocumentSpec: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var kind: DocumentKind
        public var sections: [Section]
    }

    /// The stage is in the plan only when the choice answer is one of `values`.
    public struct Condition: Codable, Equatable, Sendable {
        public var answer: String
        public var values: [String]

        enum CodingKeys: String, CodingKey {
            case answer
            case values = "in"
        }
    }

    /// `answer:<questionId>` or `document:<documentId>`.
    public enum InputRef: Codable, Equatable, Hashable, Sendable {
        case answer(String)
        case document(String)

        public init?(rawValue: String) {
            let parts = rawValue.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2, BlueprintText.isIdentifier(parts[1]) else { return nil }
            switch parts[0] {
            case "answer": self = .answer(parts[1])
            case "document": self = .document(parts[1])
            default: return nil
            }
        }

        public var rawValue: String {
            switch self {
            case let .answer(id): "answer:\(id)"
            case let .document(id): "document:\(id)"
            }
        }

        public init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            guard let ref = InputRef(rawValue: raw) else {
                throw DecodingError.dataCorrupted(.init(
                    codingPath: decoder.codingPath, debugDescription: "Input must be answer:<id> or document:<id>"
                ))
            }
            self = ref
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(rawValue)
        }
    }

    public struct TaskSpec: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var capability: GoalCapability
        public var required: Bool
        public var inputs: [InputRef]

        public init(id: String, name: String, capability: GoalCapability, required: Bool, inputs: [InputRef]) {
            self.id = id
            self.name = name
            self.capability = capability
            self.required = required
            self.inputs = inputs
        }
    }

    public struct Stage: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var summary: String
        public var dependsOn: [String]
        public var when: Condition?
        public var tasks: [TaskSpec]
        public var outputs: [String]
        public var professionalReview: [ReviewTopic]?

        public init(
            id: String, name: String, summary: String, dependsOn: [String], when: Condition?,
            tasks: [TaskSpec], outputs: [String], professionalReview: [ReviewTopic]?
        ) {
            self.id = id
            self.name = name
            self.summary = summary
            self.dependsOn = dependsOn
            self.when = when
            self.tasks = tasks
            self.outputs = outputs
            self.professionalReview = professionalReview
        }

        /// True when approval needs the user to acknowledge professional advice (D5).
        public var needsProfessionalReview: Bool { !(professionalReview ?? []).isEmpty }
    }

    public struct Link: Codable, Equatable, Sendable {
        public var title: String
        public var url: String
    }

    public struct Governance: Codable, Equatable, Sendable {
        public var maxRevisionsPerStage: Int
    }

    public var id: String
    public var version: String
    public var name: String
    public var category: Category
    public var summary: String
    public var outcomes: [String]
    public var discovery: [Question]
    public var documents: [DocumentSpec]
    public var stages: [Stage]
    public var links: [Link]?
    public var governance: Governance

    public func question(_ id: String) -> Question? { discovery.first { $0.id == id } }
    public func document(_ id: String) -> DocumentSpec? { documents.first { $0.id == id } }
    public func stage(_ id: String) -> Stage? { stages.first { $0.id == id } }

    /// The stage that produces `documentID`, if any.
    public func producer(of documentID: String) -> Stage? { stages.first { $0.outputs.contains(documentID) } }
}

/// Character-level checks shared by the loader and input parsing (no regex, so they stay Sendable).
public enum BlueprintText {
    private static let lower = Set("abcdefghijklmnopqrstuvwxyz")
    private static let digits = Set("0123456789")

    /// `^[a-z][a-z0-9_]*$`, at most 48 characters.
    public static func isIdentifier(_ value: String) -> Bool {
        guard let first = value.first, lower.contains(first), value.count <= 48 else { return false }
        return value.allSatisfy { lower.contains($0) || digits.contains($0) || $0 == "_" }
    }

    /// `^[a-z0-9]+(-[a-z0-9]+)*$`, at most 64 characters.
    public static func isSlug(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 64 else { return false }
        let parts = value.split(separator: "-", omittingEmptySubsequences: false)
        return parts.allSatisfy { !$0.isEmpty && $0.allSatisfy { lower.contains($0) || digits.contains($0) } }
    }

    /// `MAJOR.MINOR.PATCH` without leading zeros.
    public static func isSemver(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 3 && parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { digits.contains($0) } && (part == "0" || part.first != "0")
        }
    }

    /// `^https://[^\s?#]+$`, at most 200 characters.
    public static func isStaticHTTPSLink(_ value: String) -> Bool {
        guard value.hasPrefix("https://"), value.count > "https://".count, value.count <= 200 else { return false }
        return !value.contains { $0.isWhitespace || $0 == "?" || $0 == "#" }
    }

    public static func fits(_ value: String, max: Int) -> Bool { !value.isEmpty && value.count <= max }
}
