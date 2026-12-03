import ButlerCore
import CryptoKit
import Foundation

/// Swift's own check that a candidate bundle is exactly what the person was shown (S9, THREAT-MODEL T7).
///
/// The Supervisor is untrusted: it names the candidate, the baseline and the diff hash. Before Butler signs or
/// promotes anything it rebuilds the candidate itself, from the baseline it is really running and the change
/// operations shown in the review sheet, and requires the result to equal the candidate's bytes. It also recomputes
/// the diff hash the signature binds. Mirrors `butler_supervisor.application.bundles.apply_changes` and
/// `domain.proposals.diff_hash` (RFC 6902-style add, replace and remove on objects only).
public enum SupervisorCandidateCheck {
    public enum Problem: Error, Equatable {
        case unreadable
        case changeDoesNotApply(String)
        case notTheShownChange
        case diffHashMismatch
    }

    /// sha256 of the canonical JSON of `[{op, path, value}]` (sorted keys, no whitespace, `value` null when absent).
    public static func diffHash(_ changes: [SupervisorProposalDetail.Change]) -> String {
        let list = JSONValue.array(changes.map { .object(["op": .string($0.op), "path": .string($0.path), "value": $0.raw]) })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = (try? encoder.encode(list)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Throws unless `candidate` is `baseline` with `changes` applied and its parent named as `baselineVersion`.
    public static func verify(baseline: Data, candidate: Data, baselineVersion: String, diffHash: String,
                              changes: [SupervisorProposalDetail.Change]) throws {
        guard Self.diffHash(changes) == diffHash else { throw Problem.diffHashMismatch }
        guard case .object(var document)? = try? JSONDecoder().decode(JSONValue.self, from: baseline),
              let shipped = try? JSONDecoder().decode(JSONValue.self, from: candidate)
        else { throw Problem.unreadable }
        document["parent_version"] = nil
        for change in changes {
            document = try apply(change, to: document)
        }
        document["parent_version"] = .string(baselineVersion)
        guard JSONValue.object(document) == shipped else { throw Problem.notTheShownChange }
    }

    // MARK: Scope (mirrors `butler_supervisor.application.scope`)

    /// The bundle areas each approval class may change (AUTHORITY.md). `profiles.tier` is an existing profile's tier.
    static let classAreas: [String: Set<String>] = [
        "bundle.low": ["retrieval_plan", "supervision_defaults"],
        "bundle.routing": ["profiles.tier", "tiers"],
        "bundle.prompt_select": ["prompt_versions"],
    ]
    static let supervisionOrder = ["none": 0, "reflect": 1, "card": 2]

    /// Nil when `candidate` changes only what `approvalClass` may change, otherwise why not. Guardrails, the
    /// Supervisor's own `supervise.*` profiles, output-token limits and adding or removing profiles are never in a
    /// change; supervision may rise, never fall; a tier may name only models the running bundle already uses
    /// (the runtime accepts only shipped models, so these are shipped).
    public static func scopeProblem(approvalClass: String, baseline: Data, candidate: Data) -> String? {
        guard let allowed = classAreas[approvalClass] else { return "not a bundle change" }
        guard case .object(let before)? = try? JSONDecoder().decode(JSONValue.self, from: baseline),
              case .object(let after)? = try? JSONDecoder().decode(JSONValue.self, from: candidate)
        else { return "unreadable bundle" }
        var areas = Set<String>()
        for key in Set(before.keys).union(after.keys) where key != "parent_version" && before[key] != after[key] {
            guard key == "profiles" else { areas.insert(key); continue }
            guard case .object(let old)? = before[key], case .object(let new)? = after[key],
                  Set(old.keys) == Set(new.keys) else { return "profiles added or removed" }
            for (name, spec) in old where new[name] != spec {
                if name.hasPrefix("supervise.") { return "the Supervisor's own profiles" }
                guard case .object(let o) = spec, case .object(let n)? = new[name],
                      o["max_output_tokens"] == n["max_output_tokens"] else { return "output-token limits" }
                areas.insert("profiles.tier")
            }
        }
        if areas.contains("guardrails") { return "guardrails" }
        if !areas.isSubset(of: allowed) { return "outside \(approvalClass)" }
        if areas.contains("supervision_defaults"), lowersSupervision(before["supervision_defaults"], after["supervision_defaults"]) {
            return "supervision lowered"
        }
        if areas.contains("tiers"), !models(after["tiers"]).isSubset(of: models(before["tiers"])) {
            return "a model Butler does not already use"
        }
        return nil
    }

    private static func lowersSupervision(_ before: JSONValue?, _ after: JSONValue?) -> Bool {
        guard case .object(let old)? = before else { return false }
        guard case .object(let new)? = after else { return !old.isEmpty }
        return old.contains { key, value in
            guard case .string(let was) = value, case .string(let now)? = new[key] else { return true }
            return (supervisionOrder[now] ?? -1) < (supervisionOrder[was] ?? 0)
        }
    }

    /// Every {provider, model} pair named anywhere under `value`.
    private static func models(_ value: JSONValue?) -> Set<String> {
        switch value {
        case .object(let object)?:
            if case .string(let provider)? = object["provider"], case .string(let model)? = object["model"] {
                return ["\(provider)/\(model)"]
            }
            return object.values.reduce(into: Set<String>()) { $0.formUnion(models($1)) }
        case .array(let items)?:
            return items.reduce(into: Set<String>()) { $0.formUnion(models($1)) }
        default:
            return []
        }
    }

    static func apply(_ change: SupervisorProposalDetail.Change, to document: [String: JSONValue]) throws -> [String: JSONValue] {
        let segments = change.path.split(separator: "/", omittingEmptySubsequences: false).dropFirst().map(String.init)
        guard change.path.hasPrefix("/"), !segments.isEmpty, segments.allSatisfy({ !$0.isEmpty }) else {
            throw Problem.changeDoesNotApply(change.path)
        }
        return try set(change, in: document, at: segments[...])
    }

    private static func set(_ change: SupervisorProposalDetail.Change, in object: [String: JSONValue],
                            at path: ArraySlice<String>) throws -> [String: JSONValue] {
        var copy = object
        let key = path.first!
        if path.count > 1 {
            guard case .object(let child)? = object[key] else { throw Problem.changeDoesNotApply(change.path) }
            copy[key] = .object(try set(change, in: child, at: path.dropFirst()))
            return copy
        }
        switch change.op {
        case "add":
            guard object[key] == nil else { throw Problem.changeDoesNotApply(change.path) }
            copy[key] = change.raw
        case "replace":
            guard object[key] != nil else { throw Problem.changeDoesNotApply(change.path) }
            copy[key] = change.raw
        case "remove":
            guard object[key] != nil else { throw Problem.changeDoesNotApply(change.path) }
            copy[key] = nil
        default:
            throw Problem.changeDoesNotApply(change.path)
        }
        return copy
    }
}
