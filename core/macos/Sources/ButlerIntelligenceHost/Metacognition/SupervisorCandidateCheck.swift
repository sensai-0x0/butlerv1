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
