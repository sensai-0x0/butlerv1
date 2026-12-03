import Foundation

/// Builds shape-only Supervisor events (S4) from what Butler.app observes. Pure: identity hashing and the clock are
/// injected. Identifiers are never raw: sessions and turns become installation-keyed references; optional fields
/// that would not satisfy the contract (for example a caller-supplied prompt version) are left out rather than
/// letting the whole event be dead-lettered.
public struct SupervisorEventFactory: Sendable {
    public typealias Reference = @Sendable (_ prefix: String, _ raw: String) -> String

    public enum Correction: String, Sendable { case retry, stop, editQuestion = "edit_question", largerModel = "larger_model" }

    let workspaceID: String
    let reference: Reference
    let now: @Sendable () -> Date

    public init(workspaceID: String, reference: @escaping Reference, now: @escaping @Sendable () -> Date = Date.init) {
        self.workspaceID = workspaceID
        self.reference = reference
        self.now = now
    }

    // MARK: Model calls

    public func events(for trace: RuntimeCallTrace) throws -> [SupervisorEvent] {
        let objects = refs(session: trace.sessionId, request: trace.requestId)
        let correlation = reference("turn", trace.requestId)
        let tier = trace.tier.flatMap(SupervisorModelTier.init(rawValue:))
        let prompt = Self.valid(trace.promptVersion, Self.promptVersion)
        let bundle = Self.valid(trace.bundleVersion, Self.sha256)
        let call = ModelCallPayload(
            method: trace.method, profile: trace.profile, provider: Self.valid(trace.provider, Self.provider),
            model: Self.valid(trace.model, Self.modelID), modelTier: tier, promptVersion: prompt, bundleVersion: bundle,
            toolRounds: min(trace.toolRounds, 8), sourceCount: min(trace.sourceCount, 20),
            contextRefCount: min(trace.contextRefCount, 64), inputTokens: trace.inputTokens,
            outputTokens: trace.outputTokens, costMicrosUsd: trace.costMicrosUSD, latencyMs: max(trace.latencyMs, 0),
            firstEventMs: trace.firstEventMs, outcome: trace.outcome.rawValue,
            errorCode: Self.valid(trace.errorCode, Self.slug))
        var events = [try event(.modelCall(call), correlation: correlation, objects: objects)]
        if let r = trace.reflection {
            let payload = TurnReflectionPayload(
                profile: trace.profile, modelTier: tier, promptVersion: prompt, bundleVersion: bundle,
                memoryTiersQueried: r.memoryTiersQueried, memoryTiersReturned: SupervisorTiersReturned(
                    episodic: r.memoryTiersReturned.episodic, semantic: r.memoryTiersReturned.semantic,
                    procedural: r.memoryTiersReturned.procedural),
                memoryTiersCited: r.memoryTiersCited, confidence: r.confidence, missing: r.missing,
                citationCoverage: r.citationCoverage, cardStatus: r.cardStatus, lessonOutcome: r.lessonOutcome)
            events.append(try event(.turnReflection(payload), correlation: correlation, objects: objects,
                                    causation: events[0].eventId))
        }
        return events
    }

    // MARK: Host calls the runtime made (memory search, tool proposals)

    /// A host call joins the turn of the model request it served (same keyed reference as that call's
    /// `model.call`); a call that named no request is its own case.
    public func observation(_ payload: SupervisorEventPayload, requestID: String? = nil) throws -> SupervisorEvent {
        guard let requestID else {
            return try event(payload, correlation: reference("call", UUID().uuidString), objects: [])
        }
        let turn = reference("turn", requestID)
        return try event(payload, correlation: turn, objects: [.init(.turn, turn)])
    }

    public static func memorySearch(origin: String, requested: Set<MemoryTier>?, hits: [MemoryHit]) -> SupervisorEventPayload {
        let tiers: [MemoryTier] = [.episodic, .semantic, .procedural]
        func count(_ tier: MemoryTier) -> Int? {
            let n = hits.filter { $0.memoryTier == tier }.count
            return n == 0 ? nil : min(n, 20)
        }
        return .memorySearch(MemorySearchPayload(
            origin: origin, tiersRequested: tiers.filter { requested?.contains($0) ?? false },
            returned: SupervisorTiersReturned(episodic: count(.episodic), semantic: count(.semantic),
                                              procedural: count(.procedural)),
            sensitiveDropped: min(hits.filter(\.sensitive).count, 20)))
    }

    static let toolStatuses: Set<String> = ["executed", "awaiting_approval", "denied", "deduplicated", "not_allowed",
                                            "invalid_arguments", "no_executor"]
    static let toolName = try! NSRegularExpression(pattern: "^[a-z][a-z0-9_]*(\\.[a-z][a-z0-9_]*)*$")

    /// nil when the tool name is not one the contract can carry (the runtime asked for something unknown).
    public static func toolProposal(tool: String, status: String, reason: String?) -> SupervisorEventPayload? {
        guard tool.count <= 64, valid(tool, toolName) != nil else { return nil }
        let specific = reason.flatMap { toolStatuses.contains($0) ? $0 : nil }
        let resolved = status == "denied" ? (specific ?? "denied") : status
        guard toolStatuses.contains(resolved) else { return nil }
        return .toolProposal(ToolProposalPayload(tool: tool, status: resolved))
    }

    // MARK: People's actions (shape only)

    public func correction(_ kind: Correction, profile: String = "chat.default", sessionID: String?, requestID: String?,
                           tier: String? = nil) throws -> SupervisorEvent {
        let payload = UserCorrectionPayload(kind: kind.rawValue, profile: profile,
                                            modelTier: tier.flatMap(SupervisorModelTier.init(rawValue:)), bundleVersion: nil)
        return try event(.userCorrection(payload), correlation: requestID.map { reference("turn", $0) } ?? reference("sess", sessionID ?? "none"),
                         objects: refs(session: sessionID, request: requestID), actor: "person")
    }

    public func lessonDecided(_ decision: String, kind: RuntimeLessonKind, textLength: Int, lessonID: String) throws -> SupervisorEvent {
        let payload = LessonDecidedPayload(decision: decision, kind: kind, textLength: min(max(textLength, 1), 500))
        let lesson = reference("lesson", lessonID)
        return try event(.lessonDecided(payload), correlation: lesson, objects: [.init(.lesson, lesson)], actor: "person")
    }

    public func goalDecided(_ decision: String, stepCount: Int, goalID: String) throws -> SupervisorEvent {
        let goal = reference("goal", goalID)
        return try event(.goalDecided(GoalDecidedPayload(decision: decision, stepCount: min(stepCount, 32))),
                         correlation: goal, objects: [.init(.goal, goal)], actor: "person")
    }

    // MARK: Helpers

    private func refs(session: String?, request: String?) -> [SupervisorObjectRef] {
        var out: [SupervisorObjectRef] = []
        if let session { out.append(.init(.session, reference("sess", session))) }
        if let request { out.append(.init(.turn, reference("turn", request))) }
        return out
    }

    private func event(_ payload: SupervisorEventPayload, correlation: String, objects: [SupervisorObjectRef],
                       causation: String? = nil, actor: String = "butler_app") throws -> SupervisorEvent {
        try SupervisorEvent(occurredAt: now(), actorType: actor, actorId: actor == "person" ? "person-local" : "butler-app",
                            workspaceId: workspaceID, correlationId: correlation, causationId: causation, objects: objects,
                            payload: payload)
    }

    static let promptVersion = try! NSRegularExpression(pattern: "^[a-z]+-v[0-9]{1,4}$")
    static let sha256 = try! NSRegularExpression(pattern: "^[0-9a-f]{64}$")
    static let provider = try! NSRegularExpression(pattern: "^[a-z][a-z0-9_-]{0,31}$")
    static let modelID = try! NSRegularExpression(pattern: "^[a-z0-9][a-z0-9._-]{0,63}$")
    static let slug = try! NSRegularExpression(pattern: "^[a-z][a-z0-9_]{0,47}$")

    static func valid(_ value: String?, _ pattern: NSRegularExpression) -> String? {
        guard let value else { return nil }
        return pattern.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil ? value : nil
    }
}
