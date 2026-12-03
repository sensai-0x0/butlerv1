import ButlerCore
import Foundation

// MARK: - Memory (P5.2)

public struct MemoryHit: Sendable, Equatable {
    public let id: String
    public let title: String
    public let snippet: String
    public let sourceRef: String
    public let sensitive: Bool
    /// Product memory tier (ADR-0021), labelled by the host; never `.working`.
    public let memoryTier: MemoryTier

    public init(id: String, title: String, snippet: String, sourceRef: String, sensitive: Bool,
                memoryTier: MemoryTier = .semantic) {
        self.id = id
        self.title = title
        self.snippet = snippet
        self.sourceRef = sourceRef
        self.sensitive = sensitive
        self.memoryTier = memoryTier.isSearchable ? memoryTier : .semantic
    }
}

/// Read-only search over the person's own material. The production index lives in Butler for Mac
/// (encrypted store + authorized notes); the runtime never touches storage (ADR-0014).
public protocol MemoryIndexPort: Sendable {
    func search(query: String, limit: Int) async throws -> [MemoryHit]
    /// Restricted to `tiers` (nil = all). Indexes that can skip whole sources per tier should implement it.
    func search(query: String, limit: Int, tiers: Set<MemoryTier>?) async throws -> [MemoryHit]
}

extension MemoryIndexPort {
    public func search(query: String, limit: Int, tiers: Set<MemoryTier>?) async throws -> [MemoryHit] {
        let hits = try await search(query: query, limit: limit)
        guard let tiers else { return hits }
        return hits.filter { tiers.contains($0.memoryTier) }
    }
}

/// Answers `host.memory.search`: consent-scoped, bounded, and shape-only in the audit trail.
public struct MemorySearchBroker: Sendable {
    public static let maxLimit = 20
    private let index: MemoryIndexPort
    private let consent: CloudInferenceConsentStore
    private let observe: SupervisorObserver?

    public init(index: MemoryIndexPort, consent: CloudInferenceConsentStore, observe: SupervisorObserver? = nil) {
        self.index = index
        self.consent = consent
        self.observe = observe
    }

    /// The optional model request id a host call names (1–128 characters), or nil.
    static func requestID(_ params: [String: JSONValue]) -> String? {
        guard let id = params["requestId"]?.stringValue, (1...128).contains(id.count) else { return nil }
        return id
    }

    public func search(params: [String: JSONValue]) async throws -> [String: JSONValue] {
        guard let query = params["query"]?.stringValue, !query.isEmpty, query.count <= 2000,
              let limit = params["limit"]?.intValue, (1...Self.maxLimit).contains(limit),
              case .some(let tiers) = MemoryTierParams.parse(params["memoryTiers"]) else {
            throw RuntimeHostError.runtime(RuntimeErrorPayload(code: .invalidRequest, message: "The memory request was not valid."))
        }
        if params["requestId"] != nil, Self.requestID(params) == nil {
            throw RuntimeHostError.runtime(RuntimeErrorPayload(code: .invalidRequest, message: "The memory request was not valid."))
        }
        // Memory leaves the Mac only inside a cloud prompt, so it needs the same consent.
        guard await consent.cloudInferenceConsent().enabled else {
            throw RuntimeHostError.runtime(RuntimeErrorPayload(code: .policyDenied, message: "Cloud inference is turned off in Butler's settings."))
        }
        let hits = try await index.search(query: query, limit: limit, tiers: tiers).prefix(limit)
        await observe?(SupervisorEventFactory.memorySearch(origin: "context", requested: tiers, hits: Array(hits)),
                       Self.requestID(params))
        return ["items": .array(hits.map { hit in
            .object([
                "id": .string(String(hit.id.prefix(128))),
                "title": .string(String(hit.title.prefix(200))),
                "snippet": .string(String(hit.snippet.prefix(2000))),
                "sourceRef": .string(String(hit.sourceRef.prefix(256))),
                "sensitivity": .string(hit.sensitive ? "sensitive" : "normal"),
                "memoryTier": .string(hit.memoryTier.rawValue),
            ])
        })]
    }
}

// MARK: - Tool proposals (P5.6)

public enum SuggestedGoalProposalOutcome: Sendable, Equatable {
    case queued(proposalID: String)
    case duplicate
}

/// Receives model-proposed goals for the person to approve (P6.2). Nothing is created until they do.
public protocol SuggestedGoalProposalSink: Sendable {
    func propose(_ blueprint: SuggestedGoalBlueprint, proposalID: String) async -> SuggestedGoalProposalOutcome
}

/// Answers `host.tool.propose` (ADR-0017): allow-list → argument schema → the ToolRegistry gate →
/// executor. Reads run immediately; writes are queued for the person's approval.
public struct ToolProposalBroker: Sendable {
    private let permissions: PermissionBroker
    private let registry: ToolRegistry
    private let memory: MemoryIndexPort
    private let goals: SuggestedGoalProposalSink
    private let lessons: LessonProposalSink?
    private let store: StorePort?
    private let clock: ClockPort?
    private let observe: SupervisorObserver?

    public init(permissions: PermissionBroker, registry: ToolRegistry, memory: MemoryIndexPort, goals: SuggestedGoalProposalSink,
                lessons: LessonProposalSink? = nil, store: StorePort? = nil, clock: ClockPort? = nil,
                observe: SupervisorObserver? = nil) {
        self.observe = observe
        self.lessons = lessons
        self.permissions = permissions
        self.registry = registry
        self.memory = memory
        self.goals = goals
        self.store = store
        self.clock = clock
    }

    public func propose(params: [String: JSONValue]) async throws -> [String: JSONValue] {
        guard let callID = params["toolCallId"]?.stringValue, (1...128).contains(callID.count),
              let name = params["name"]?.stringValue, case .object(let arguments)? = params["arguments"] else {
            throw RuntimeHostError.runtime(RuntimeErrorPayload(code: .invalidRequest, message: "The tool proposal was not valid."))
        }
        let requestID = MemorySearchBroker.requestID(params)
        let result = try await decide(callID: callID, name: name, arguments: arguments, requestID: requestID)
        if let observe, case .string(let status)? = result["status"],
           let payload = SupervisorEventFactory.toolProposal(tool: name, status: status, reason: result["reason"]?.stringValue) {
            await observe(payload, requestID)
        }
        return result
    }

    private func decide(callID: String, name: String, arguments: [String: JSONValue],
                        requestID: String?) async throws -> [String: JSONValue] {
        guard await permissions.mayPropose(name), let meta = registry.metadata(for: name) else {
            return Self.result("denied", reason: "not_allowed")
        }
        do {
            try JSONSchemaValidator.validate(payload: .object(arguments), against: meta.inputSchema)
        } catch {
            return Self.result("denied", reason: "invalid_arguments")
        }
        switch name {
        case "memory.search":
            try await gate(meta: meta, callID: callID, arguments: arguments, approval: .notRequired)
            let query = arguments["query"]?.stringValue ?? ""
            let limit = min(max(arguments["limit"]?.intValue ?? 5, 1), 10)
            let found = try await memory.search(query: query, limit: limit)
            await observe?(SupervisorEventFactory.memorySearch(origin: "tool", requested: nil, hits: found), requestID)
            let hits = found.filter { !$0.sensitive }
            return Self.result("executed", output: ["items": .array(hits.map {
                .object(["title": .string($0.title), "snippet": .string(String($0.snippet.prefix(1000))),
                         "sourceRef": .string($0.sourceRef), "memoryTier": .string($0.memoryTier.rawValue)])
            })])
        case "goals.create":
            let blueprint: SuggestedGoalBlueprint
            do {
                blueprint = try JSONDecoder().decode(SuggestedGoalBlueprint.self, from: JSONEncoder().encode(JSONValue.object(arguments)))
                _ = try blueprint.compile(registry: registry)
            } catch {
                return Self.result("denied", reason: "invalid_blueprint")
            }
            try await gate(meta: meta, callID: callID, arguments: arguments, approval: .pending)
            switch await goals.propose(blueprint, proposalID: callID) {
            case .queued(let id): return Self.result("awaiting_approval", output: ["proposalId": .string(id)])
            case .duplicate: return Self.result("deduplicated")
            }
        case Self.lessonTool:
            guard let lessons else { return Self.result("denied", reason: "no_executor") }
            guard let proposal = Self.lesson(from: arguments) else { return Self.result("denied", reason: "invalid_lesson") }
            try await gate(meta: meta, callID: callID, arguments: arguments, approval: .pending)
            return Self.result(for: await lessons.propose(proposal, proposalID: callID))
        default:
            return Self.result("denied", reason: "no_executor")
        }
    }

    /// Runs the registry's 6-step pre-call gate so every proposal is audited like any other tool call.
    /// A write that still needs approval is expected to stop at the approval step.
    private func gate(meta: ToolMetadata, callID: String, arguments: [String: JSONValue], approval: ApprovalStatus) async throws {
        guard let store, let clock else { return }
        let step = PlanStep(stepID: callID, tool: meta.name, purpose: "model proposal", riskLevel: meta.riskLevel,
                            approvalRequired: meta.riskLevel != .read)
        do {
            _ = try await registry.evaluatePreCallGate(step: step, runID: "runtime", taskID: "runtime-\(callID)",
                                                       targetRecord: callID, arguments: arguments, completedStepIDs: [],
                                                       satisfiedPreconditions: [], approvalStatus: approval,
                                                       clock: clock, store: store)
        } catch ToolRegistry.GateError.approvalRequired {
            return  // expected for writes: the approval UI decides
        }
    }

    static func result(_ status: String, output: [String: JSONValue]? = nil, reason: String? = nil) -> [String: JSONValue] {
        var out = output
        if let reason { out = (out ?? [:]).merging(["reason": .string(reason)]) { a, _ in a } }
        return ["status": .string(status), "output": out.map(JSONValue.object) ?? .null]
    }
}

// MARK: - Intent (P5.4) and goal planning (P6.2)

public enum UserIntent: String, Sendable, CaseIterable {
    case question, summarize, draft
    case planGoal = "plan_goal"
    case other
}

/// Structured intent interpretation on the fast tier. Never guesses: any failure means `.question`
/// (plain chat), so a schema violation can never trigger an action.
public struct IntentInterpreter: Sendable {
    public typealias ConnectionProvider = @Sendable () async throws -> RuntimeConnection
    private let connection: ConnectionProvider

    public init(connection: @escaping ConnectionProvider) {
        self.connection = connection
    }

    static let schema: [String: JSONValue] = [
        "type": .string("object"), "additionalProperties": .bool(false), "required": .array([.string("intent")]),
        "properties": .object(["intent": .object(["type": .string("string"),
                                                  "enum": .array(UserIntent.allCases.map { .string($0.rawValue) })])]),
    ]

    public func interpret(_ text: String) async -> UserIntent {
        let request = RuntimeModelRequest(modelProfile: "classify.intent", messages: [.user(String(text.prefix(4000)))],
                                          responseSchema: Self.schema, maxOutputTokens: 100,
                                          metadata: RuntimeRequestMetadata(useContext: false))
        guard let output = try? await connection().generate(request, timeout: .seconds(20)).structuredOutput,
              let raw = output["intent"]?.stringValue, let intent = UserIntent(rawValue: raw) else {
            return .question
        }
        return intent
    }
}

/// Asks the runtime (deep tier) for a goal blueprint. The result is only a proposal for the person.
public struct SuggestedGoalPlanner: Sendable {
    public typealias ConnectionProvider = @Sendable () async throws -> RuntimeConnection
    private let connection: ConnectionProvider
    private let registry: ToolRegistry

    public init(registry: ToolRegistry = ToolRegistry(), connection: @escaping ConnectionProvider) {
        self.registry = registry
        self.connection = connection
    }

    public func propose(goal: String) async throws -> SuggestedGoalBlueprint {
        let request = RuntimeModelRequest(modelProfile: "plan.goal", messages: [.user(String(goal.prefix(4000)))],
                                          responseSchema: Self.schema)
        guard let output = try await connection().generate(request, timeout: .seconds(180)).structuredOutput else {
            throw RuntimeHostError.protocolViolation("no blueprint")
        }
        let blueprint = try JSONDecoder().decode(SuggestedGoalBlueprint.self, from: JSONEncoder().encode(JSONValue.object(output)))
        _ = try blueprint.compile(registry: registry)  // must form a valid, acyclic plan before anyone sees it
        return blueprint
    }

    /// Mirrors `shared/schemas/runtime/SuggestedGoalBlueprint.schema.json`.
    public static let schema: [String: JSONValue] = {
        let stepID: JSONValue = .object(["type": .string("string"), "pattern": .string("^[a-z][a-z0-9_-]{0,31}$")])
        let step: JSONValue = .object([
            "type": .string("object"), "additionalProperties": .bool(false),
            "required": .array(["id", "title", "kind", "dependsOn"].map { .string($0) }),
            "properties": .object([
                "id": stepID,
                "title": .object(["type": .string("string"), "minLength": .int(1), "maxLength": .int(160)]),
                "detail": .object(["type": .string("string"), "maxLength": .int(1000)]),
                "kind": .object(["type": .string("string"), "enum": .array([.string("manual"), .string("assisted")])]),
                "dependsOn": .object(["type": .string("array"), "maxItems": .int(20), "items": stepID]),
            ]),
        ])
        return [
            "type": .string("object"), "additionalProperties": .bool(false),
            "required": .array(["title", "objective", "steps"].map { .string($0) }),
            "properties": .object([
                "title": .object(["type": .string("string"), "minLength": .int(1), "maxLength": .int(120)]),
                "objective": .object(["type": .string("string"), "minLength": .int(1), "maxLength": .int(1000)]),
                "steps": .object(["type": .string("array"), "minItems": .int(1), "maxItems": .int(20), "items": step]),
            ]),
        ]
    }()
}
