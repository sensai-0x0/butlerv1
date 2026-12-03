import Foundation

// Mirrors shared/schemas/runtime/Supervision.schema.json (ADR-0021, ADR-0022).

/// Supervision objects are `additionalProperties: false`; unlike lenient Codable, reject unknown keys so a
/// shape-only reflection can never smuggle free text (fail closed).
struct AnyKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

func rejectUnknownKeys(_ decoder: Decoder, allowed: Set<String>) throws {
    let keys = try decoder.container(keyedBy: AnyKey.self).allKeys.map(\.stringValue)
    if let unknown = keys.first(where: { !allowed.contains($0) }) {
        throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "unknown key \(unknown)"))
    }
}

/// The person's product memory tiers. `working` is the live conversation and is never searched.
public enum MemoryTier: String, Codable, Sendable, CaseIterable, Hashable {
    case working, episodic, semantic, procedural

    public static let searchable: [MemoryTier] = [.episodic, .semantic, .procedural]
    public var isSearchable: Bool { self != .working }
}

public enum RuntimeSupervisionLevel: String, Codable, Sendable, Equatable {
    case none, reflect, card
}

public enum RuntimeConfidence: String, Codable, Sendable, Equatable {
    case low, medium, high
}

public enum RuntimeMissingKind: String, Codable, Sendable, Equatable {
    case none, procedure, clarification
    case personalContext = "personal_context"
    case pastEvent = "past_event"
    case externalFact = "external_fact"
}

/// Shown under an answer, collapsed by default. Content: never stored in telemetry or sent to the Supervisor.
public struct RuntimeReasoningCard: Codable, Sendable, Equatable {
    public struct Basis: Codable, Sendable, Equatable {
        public let sourceIndex: Int?
        public let memoryTier: MemoryTier

        public init(sourceIndex: Int?, memoryTier: MemoryTier) {
            self.sourceIndex = sourceIndex
            self.memoryTier = memoryTier
        }
    }

    public let basedOn: [Basis]
    public let assumptions: [String]
    public let confidence: RuntimeConfidence
    public let openQuestions: [String]
    public let nextStep: String?

    static let maxBasis = 8, maxItems = 3, maxText = 200

    private enum CodingKeys: String, CodingKey, CaseIterable { case basedOn, assumptions, confidence, openQuestions, nextStep }

    public init(basedOn: [Basis], assumptions: [String], confidence: RuntimeConfidence, openQuestions: [String],
                nextStep: String?) {
        self.basedOn = basedOn
        self.assumptions = assumptions
        self.confidence = confidence
        self.openQuestions = openQuestions
        self.nextStep = nextStep
    }

    public init(from decoder: Decoder) throws {
        try rejectUnknownKeys(decoder, allowed: Set(CodingKeys.allCases.map(\.rawValue)))
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(basedOn: try c.decode([Basis].self, forKey: .basedOn), assumptions: try c.decode([String].self, forKey: .assumptions),
                  confidence: try c.decode(RuntimeConfidence.self, forKey: .confidence),
                  openQuestions: try c.decode([String].self, forKey: .openQuestions),
                  nextStep: try c.decodeIfPresent(String.self, forKey: .nextStep))
    }

    /// Schema bounds, re-checked by the host because the runtime is untrusted.
    public var isWithinBounds: Bool {
        let texts = assumptions + openQuestions + (nextStep.map { [$0] } ?? [])
        return basedOn.count <= Self.maxBasis && assumptions.count <= Self.maxItems && openQuestions.count <= Self.maxItems
            && texts.allSatisfy { !$0.isEmpty && $0.count <= Self.maxText }
            && basedOn.allSatisfy { basis in basis.sourceIndex.map { (1...20).contains($0) } ?? (basis.memoryTier == .working) }
    }
}

/// Shape-only reflection on one turn: enums, integers and booleans only.
public struct RuntimeTurnReflection: Codable, Sendable, Equatable {
    public enum CitationCoverage: String, Codable, Sendable { case none, partial, full }
    public enum CardStatus: String, Codable, Sendable {
        case ok, skipped, invalid, timeout, error
        case hostRejected = "host_rejected"
    }
    public enum LessonOutcome: String, Codable, Sendable {
        case none, queued, duplicate, denied
        case notOffered = "not_offered"
        case droppedSensitive = "dropped_sensitive"
    }
    public struct TiersReturned: Codable, Sendable, Equatable {
        public let episodic: Int?
        public let semantic: Int?
        public let procedural: Int?
    }

    public let v: Int
    public let memoryTiersQueried: [MemoryTier]
    public let memoryTiersReturned: TiersReturned
    public let memoryTiersCited: [MemoryTier]
    public let confidence: RuntimeConfidence?
    public let missing: [RuntimeMissingKind]
    public let citationCoverage: CitationCoverage
    public let cardStatus: CardStatus
    public let lessonOutcome: LessonOutcome

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case v, memoryTiersQueried, memoryTiersReturned, memoryTiersCited, confidence, missing, citationCoverage,
             cardStatus, lessonOutcome
    }

    public init(v: Int, memoryTiersQueried: [MemoryTier], memoryTiersReturned: TiersReturned, memoryTiersCited: [MemoryTier],
                confidence: RuntimeConfidence?, missing: [RuntimeMissingKind], citationCoverage: CitationCoverage,
                cardStatus: CardStatus, lessonOutcome: LessonOutcome) {
        self.v = v
        self.memoryTiersQueried = memoryTiersQueried
        self.memoryTiersReturned = memoryTiersReturned
        self.memoryTiersCited = memoryTiersCited
        self.confidence = confidence
        self.missing = missing
        self.citationCoverage = citationCoverage
        self.cardStatus = cardStatus
        self.lessonOutcome = lessonOutcome
    }

    public init(from decoder: Decoder) throws {
        try rejectUnknownKeys(decoder, allowed: Set(CodingKeys.allCases.map(\.rawValue)))
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let version = try c.decode(Int.self, forKey: .v)
        guard version == 1 else {
            throw DecodingError.dataCorruptedError(forKey: .v, in: c, debugDescription: "unsupported reflection version")
        }
        self.init(v: version, memoryTiersQueried: try c.decode([MemoryTier].self, forKey: .memoryTiersQueried),
                  memoryTiersReturned: try c.decode(TiersReturned.self, forKey: .memoryTiersReturned),
                  memoryTiersCited: try c.decode([MemoryTier].self, forKey: .memoryTiersCited),
                  confidence: try c.decodeIfPresent(RuntimeConfidence.self, forKey: .confidence),
                  missing: try c.decode([RuntimeMissingKind].self, forKey: .missing),
                  citationCoverage: try c.decode(CitationCoverage.self, forKey: .citationCoverage),
                  cardStatus: try c.decode(CardStatus.self, forKey: .cardStatus),
                  lessonOutcome: try c.decode(LessonOutcome.self, forKey: .lessonOutcome))
    }

    /// Copy with a host-decided card status (e.g. the host stripped an out-of-bounds card).
    public func with(cardStatus: CardStatus) -> RuntimeTurnReflection {
        RuntimeTurnReflection(v: v, memoryTiersQueried: memoryTiersQueried, memoryTiersReturned: memoryTiersReturned,
                              memoryTiersCited: memoryTiersCited, confidence: confidence, missing: missing,
                              citationCoverage: citationCoverage, cardStatus: cardStatus, lessonOutcome: lessonOutcome)
    }
}

public enum RuntimeLessonKind: String, Codable, Sendable, Equatable {
    case lesson, decision, fact
}

/// Arguments of `memory.note.propose`. Nothing is stored until the person approves.
public struct RuntimeLessonProposal: Codable, Sendable, Equatable {
    public let kind: RuntimeLessonKind
    public let text: String
    public let sourceRefs: [String]

    public init(kind: RuntimeLessonKind, text: String, sourceRefs: [String]) {
        self.kind = kind
        self.text = text
        self.sourceRefs = sourceRefs
    }

    public var isWithinBounds: Bool {
        (1...500).contains(text.count) && sourceRefs.count <= 5 && Set(sourceRefs).count == sourceRefs.count
            && sourceRefs.allSatisfy { (1...256).contains($0.count) }
    }
}

public enum RuntimeBundleVersion {
    /// sha256 hex of the active behaviour bundle's canonical JSON (ADR-0022).
    public static func isValid(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
    }
}
