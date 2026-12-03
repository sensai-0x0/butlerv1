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
}
