import Foundation

/// What a capability adapter is given: resolved inputs for one task and the documents to draft.
public struct CapabilityRequest: Sendable, Equatable {
    public struct Answer: Sendable, Equatable {
        public let questionID: String
        public let prompt: String
        public let text: String
        public let provenance: Provenance

        public init(questionID: String, prompt: String, text: String, provenance: Provenance) {
            self.questionID = questionID
            self.prompt = prompt
            self.text = text
            self.provenance = provenance
        }
    }

    public struct Source: Sendable, Equatable {
        public let documentID: String
        public let name: String
        public let sections: [(title: String, text: String)]

        public init(documentID: String, name: String, sections: [(title: String, text: String)]) {
            self.documentID = documentID
            self.name = name
            self.sections = sections
        }

        public static func == (lhs: Source, rhs: Source) -> Bool {
            lhs.documentID == rhs.documentID && lhs.name == rhs.name
                && lhs.sections.map(\.title) == rhs.sections.map(\.title)
                && lhs.sections.map(\.text) == rhs.sections.map(\.text)
        }
    }

    public let goalTitle: String
    public let stageID: String
    public let stageName: String
    public let task: GoalBlueprint.TaskSpec
    /// The stage's `startedAtGeneration` when the request was built.
    public let generation: Int
    public let answers: [Answer]
    public let sources: [Source]
    public let targets: [GoalBlueprint.DocumentSpec]

    public init(
        goalTitle: String, stageID: String, stageName: String, task: GoalBlueprint.TaskSpec, generation: Int,
        answers: [Answer], sources: [Source], targets: [GoalBlueprint.DocumentSpec]
    ) {
        self.goalTitle = goalTitle
        self.stageID = stageID
        self.stageName = stageName
        self.task = task
        self.generation = generation
        self.answers = answers
        self.sources = sources
        self.targets = targets
    }
}

/// What an adapter returns. Drafts are keyed by document id; every section must be a draft
/// (`modelEstimate` or `recommendation`), never something claiming to be the user's.
public struct CapabilityResult: Sendable, Equatable {
    public let drafts: [String: [DocumentSection]]
    public let notes: [String]

    public init(drafts: [String: [DocumentSection]] = [:], notes: [String] = []) {
        self.drafts = drafts
        self.notes = notes
    }
}

public protocol CapabilityAdapter: Sendable {
    var capability: GoalCapability { get }
    func isAvailable() async -> Bool
    func run(_ request: CapabilityRequest) async throws -> CapabilityResult
}

public enum CapabilityError: Error, Equatable, Sendable {
    /// No adapter exists for this capability: the user does this task (G4.2.2).
    case manualOnly
    /// An adapter exists but cannot run now (for example the on-device model is off).
    case unavailable
    case timedOut
    case cancelled
    /// The adapter returned something outside the contract; nothing was kept (G4.2.3).
    case invalidOutput(String)
    case failed
}

/// Routes a task to its capability adapter, bounds it in time, and validates what comes back.
public struct CapabilityRouter: Sendable {
    public static let defaultTimeoutSeconds: Double = 60
    public static let maxNotes = 20
    public static let maxNoteLength = 500

    private let adapters: [GoalCapability: any CapabilityAdapter]
    private let timeoutSeconds: Double

    public init(adapters: [any CapabilityAdapter], timeoutSeconds: Double = defaultTimeoutSeconds) {
        self.adapters = Dictionary(adapters.map { ($0.capability, $0) }, uniquingKeysWith: { first, _ in first })
        self.timeoutSeconds = timeoutSeconds
    }

    /// Whether a capability can run now; `.manualOnly` or `.unavailable` otherwise.
    public func availability(of capability: GoalCapability) async -> Result<Void, CapabilityError> {
        guard let adapter = adapters[capability] else { return .failure(.manualOnly) }
        return await adapter.isAvailable() ? .success(()) : .failure(.unavailable)
    }

    public func run(_ request: CapabilityRequest) async -> Result<CapabilityResult, CapabilityError> {
        guard let adapter = adapters[request.task.capability] else { return .failure(.manualOnly) }
        guard await adapter.isAvailable() else { return .failure(.unavailable) }
        let timeout = timeoutSeconds
        let outcome: Result<CapabilityResult, CapabilityError> = await withTaskGroup(
            of: Result<CapabilityResult, CapabilityError>?.self
        ) { group in
            group.addTask {
                do { return .success(try await adapter.run(request)) }
                catch is CancellationError { return .failure(.cancelled) }
                catch { return .failure(.failed) }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                return Task.isCancelled ? nil : .failure(.timedOut)
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? .failure(.cancelled)
        }
        if Task.isCancelled { return .failure(.cancelled) }
        return outcome.flatMap { Self.validate($0, for: request) }
    }

    /// Enforces the result contract. Untrusted output never reaches the store unchecked.
    public static func validate(
        _ result: CapabilityResult, for request: CapabilityRequest
    ) -> Result<CapabilityResult, CapabilityError> {
        let targets = Dictionary(request.targets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (docID, sections) in result.drafts {
            guard let spec = targets[docID] else { return .failure(.invalidOutput("unexpected document \(docID)")) }
            let allowed = Set(spec.sections.map(\.id))
            for section in sections {
                guard allowed.contains(section.id) else {
                    return .failure(.invalidOutput("unexpected section \(section.id)"))
                }
                guard section.provenance == .modelEstimate || section.provenance == .recommendation else {
                    return .failure(.invalidOutput("drafts cannot claim \(section.provenance.rawValue)"))
                }
                let text = section.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, text.count <= DocumentSection.maxTextLength else {
                    return .failure(.invalidOutput("section \(section.id) is empty or too long"))
                }
            }
        }
        guard result.notes.count <= maxNotes, result.notes.allSatisfy({ $0.count <= maxNoteLength }) else {
            return .failure(.invalidOutput("too many or too long notes"))
        }
        return .success(result)
    }
}
