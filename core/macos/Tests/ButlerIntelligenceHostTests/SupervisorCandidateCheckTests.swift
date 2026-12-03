import ButlerCore
import Foundation
@testable import ButlerIntelligenceHost
import Testing

/// Swift rebuilds the candidate from the baseline it runs and the changes the person saw (THREAT-MODEL T7).
@Suite struct SupervisorCandidateCheckTests {
    typealias Change = SupervisorProposalDetail.Change
    static let changes = [Change(op: "replace", path: "/a/q", value: "2", raw: .int(2)),
                          Change(op: "remove", path: "/x", value: "", raw: .null)]
    /// From Python: sha256(canonical_json([{op, path, value}, ...])) for `changes`.
    static let pythonDiffHash = "5b90ee1a3789a23b209b6b6fa3daddb4e44ddd69c7ffc114ce6b22ba077f4c3d"
    static let baseline = Data(#"{"a":{"q":3,"r":"keep"},"x":1}"#.utf8)
    static let candidate = Data(#"{"a":{"q":2,"r":"keep"},"parent_version":"base"}"#.utf8)

    @Test func diffHashMatchesPythonsCanonicalForm() {
        #expect(SupervisorCandidateCheck.diffHash(Self.changes) == Self.pythonDiffHash)
    }

    @Test func acceptsExactlyTheShownChange() throws {
        try SupervisorCandidateCheck.verify(baseline: Self.baseline, candidate: Self.candidate, baselineVersion: "base",
                                            diffHash: Self.pythonDiffHash, changes: Self.changes)
    }

    @Test func refusesAnythingElse() {
        func problem(baseline: Data = Self.baseline, candidate: Data = Self.candidate, version: String = "base",
                     hash: String = Self.pythonDiffHash, changes: [Change] = Self.changes) -> SupervisorCandidateCheck.Problem? {
            do {
                try SupervisorCandidateCheck.verify(baseline: baseline, candidate: candidate, baselineVersion: version,
                                                    diffHash: hash, changes: changes)
                return nil
            } catch { return error as? SupervisorCandidateCheck.Problem }
        }
        // The candidate carries an extra change the sheet never showed.
        #expect(problem(candidate: Data(#"{"a":{"q":2,"r":"other"},"parent_version":"base"}"#.utf8)) == .notTheShownChange)
        // Built on another parent.
        #expect(problem(version: "elsewhere") == .notTheShownChange)
        // The signed hash is not the hash of the shown changes.
        #expect(problem(hash: String(repeating: "0", count: 64)) == .diffHashMismatch)
        // Changes that cannot apply to the baseline.
        let missing = [Change(op: "replace", path: "/nope/q", value: "2", raw: .int(2))]
        #expect(problem(hash: SupervisorCandidateCheck.diffHash(missing), changes: missing) == .changeDoesNotApply("/nope/q"))
        let adding = [Change(op: "add", path: "/x", value: "2", raw: .int(2))]
        #expect(problem(hash: SupervisorCandidateCheck.diffHash(adding), changes: adding) == .changeDoesNotApply("/x"))
        #expect(problem(baseline: Data("[]".utf8)) == .unreadable)
    }

    // MARK: Scope (known gaps after S9)

    static let scopeBase = Data(#"""
    {"guardrails":[],"profiles":{"chat.default":{"max_output_tokens":16000},"supervise.reflect":{"max_output_tokens":4000,"tier":"standard"}},"retrieval_plan":{"per_tier_quota":3},"supervision_defaults":{"chat":"reflect"},"tiers":{"fast":[{"model":"m-a","provider":"p"},{"model":"m-b","provider":"q"}]}}
    """#.utf8)

    static func scope(_ approvalClass: String, _ edit: (inout [String: JSONValue]) -> Void) -> String? {
        guard case .object(var document)? = try? JSONDecoder().decode(JSONValue.self, from: scopeBase) else { return "?" }
        edit(&document)
        document["parent_version"] = .string("base")
        let candidate = try! JSONEncoder().encode(JSONValue.object(document))
        return SupervisorCandidateCheck.scopeProblem(approvalClass: approvalClass, baseline: scopeBase, candidate: candidate)
    }

    static func setting(_ path: [String], _ value: JSONValue?, in document: inout [String: JSONValue]) {
        guard let key = path.first else { return }
        if path.count == 1 { document[key] = value; return }
        guard case .object(var child)? = document[key] else { return }
        setting(Array(path.dropFirst()), value, in: &child)
        document[key] = .object(child)
    }

    @Test func eachClassMayChangeOnlyItsOwnArea() {
        #expect(Self.scope("bundle.low") { Self.setting(["retrieval_plan", "per_tier_quota"], .int(2), in: &$0) } == nil)
        #expect(Self.scope("bundle.low") { Self.setting(["supervision_defaults", "chat"], .string("card"), in: &$0) } == nil)
        #expect(Self.scope("bundle.routing") {
            Self.setting(["profiles", "chat.default"], .object(["max_output_tokens": .int(16000), "tier": .string("standard")]), in: &$0)
        } == nil)
        #expect(Self.scope("bundle.routing") {
            Self.setting(["tiers", "fast"], .array([.object(["model": .string("m-b"), "provider": .string("q")])]), in: &$0)
        } == nil)
        #expect(Self.scope("bundle.low") { Self.setting(["tiers", "fast"], .array([]), in: &$0) } != nil)
        #expect(Self.scope("bundle.prompt_select") { Self.setting(["retrieval_plan", "per_tier_quota"], .int(2), in: &$0) } != nil)
        #expect(Self.scope("repo") { Self.setting(["retrieval_plan", "per_tier_quota"], .int(2), in: &$0) } != nil)
    }

    @Test func neverGuardrailsSupervisorProfilesLowerSupervisionOrNewModels() {
        #expect(Self.scope("bundle.low") { Self.setting(["guardrails"], .array([.null]), in: &$0) } == "guardrails")
        #expect(Self.scope("bundle.routing") {
            Self.setting(["profiles", "supervise.reflect"], .object(["max_output_tokens": .int(4000), "tier": .string("deep")]), in: &$0)
        } == "the Supervisor's own profiles")
        #expect(Self.scope("bundle.routing") {
            Self.setting(["profiles", "chat.default"], .object(["max_output_tokens": .int(64000)]), in: &$0)
        } == "output-token limits")
        #expect(Self.scope("bundle.routing") {
            Self.setting(["profiles", "chat.extra"], .object(["max_output_tokens": .int(10)]), in: &$0)
        } == "profiles added or removed")
        #expect(Self.scope("bundle.low") { Self.setting(["supervision_defaults", "chat"], .string("none"), in: &$0) } == "supervision lowered")
        #expect(Self.scope("bundle.low") { Self.setting(["supervision_defaults", "chat"], nil, in: &$0) } == "supervision lowered")
        #expect(Self.scope("bundle.routing") {
            Self.setting(["tiers", "fast"], .array([.object(["model": .string("unreleased"), "provider": .string("p")])]), in: &$0)
        } == "a model Butler does not already use")
    }
}
