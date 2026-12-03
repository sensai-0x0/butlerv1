import ButlerCore
import CryptoKit
@testable import ButlerIntelligenceHost
import Foundation
import Testing

/// S7: what Swift signs must be exactly what the Python Supervisor rebuilds and verifies.
@Suite struct SupervisorApprovalSigningTests {
    static let detail = SupervisorProposalDetail([
        "proposal": .object([
            "proposal_id": .string("prp-1234"), "version": .int(1), "title": .string("Retrieve fewer items"),
            "problem_statement": .string("Memory returned but not cited."), "approval_class": .string("bundle.low"),
            "status": .string("awaiting_approval"), "proposed_diff_hash": .string(String(repeating: "d", count: 64)),
            "rollback_plan": .string("Restore the previous bundle."), "confidence": .double(0.7),
            "candidate_bundle_version": .string(String(repeating: "c", count: 64)),
            "baseline_versions": .object(["bundle": .string(String(repeating: "b", count: 64))]),
            "proposed_changes": .array([.object(["op": .string("replace"), "path": .string("/retrieval_plan/per_tier_quota"),
                                                 "value": .int(2)])]),
            "expected_benefits": .array([.string("Less noise.")]), "expected_risks": .array([.string("A miss.")]),
        ]),
        "findings": .array([.object(["title": .string("Sources not cited"), "status": .string("substantiated"),
                                     "epistemic_status": .string("observed"), "confidence": .double(0.7)])]),
        "experiments": .array([.object([
            "result": .string("passed"), "proposal_version": .int(1), "diff_hash": .string(String(repeating: "d", count: 64)),
            "baseline_metrics": .object(["retrieval.precision": .double(0.3)]),
            "candidate_metrics": .object(["retrieval.precision": .double(0.41)]),
            "regressions": .array([]), "reproducibility_manifest": .object(["cases": .int(12)]),
        ])]),
    ])!

    @Test func detailIsReadDefensively() {
        let detail = Self.detail
        #expect(detail.isBundle && detail.passedExperiment?.metrics.first?.candidate == 0.41)
        #expect(detail.changes.first?.value == "2" && detail.findings.count == 1)
        #expect(SupervisorProposalDetail(["proposal": .object(["title": .string("no id")])]) == nil)
    }

    @Test func timestampsAreWholeSeconds() {
        #expect(SupervisorApprovalSigner.timestamp(Date(timeIntervalSince1970: 1_800_000_000.987)) == "2027-01-15T08:00:00Z")
    }

    @Test(.enabled(if: RuntimeLaunchConfiguration.locateUV() != nil, "uv is not installed"))
    func pythonVerifiesWhatSwiftSigns() async throws {
        let key = Curve25519.Signing.PrivateKey()
        let approval = try SupervisorApprovalSigner.sign(
            proposal: Self.detail, decision: "approved", rationale: "Looks right — “quoted” café.",
            decidedAt: Date(timeIntervalSince1970: 1_800_000_000.5), ttlHours: 24, authentication: .testStub,
            workspaceID: "ws-test", privateKey: key)
        #expect(String(decoding: try approval.signingPayload(), as: UTF8.self).contains(#""workspace_id":"ws-test""#))
        // Base64 on argv: Foundation hands arguments over in decomposed Unicode, which frames never are.
        let json = try SupervisorCanonical.encoder().encode(approval).base64EncodedString()
        let payload = try approval.signingPayload().base64EncodedString()
        let script = """
        import base64, sys
        from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey
        from butler_supervisor.domain.governance import ApprovalDecision, signing_key_id
        a = ApprovalDecision.model_validate_json(base64.b64decode(sys.argv[1]))
        python, swift = a.signing_payload(), base64.b64decode(sys.argv[2])
        assert python == swift, f"payload bytes differ:\\nPY {python!r}\\nSW {swift!r}"
        public = base64.b64decode(sys.argv[3])
        assert a.signing_key_id == signing_key_id(public), "key id differs"
        assert a.workspace_id == "ws-test", "workspace not bound"
        Ed25519PublicKey.from_public_bytes(public).verify(base64.b64decode(a.signature), a.signing_payload())
        print("verified")
        """
        let process = Process()
        process.executableURL = RuntimeLaunchConfiguration.locateUV()!
        process.arguments = ["run", "--project", SupervisorProcessIntegrationTests.package.path, "--locked", "--quiet",
                             "python", "-c", script, json, payload, key.publicKey.rawRepresentation.base64EncodedString()]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = out
        try process.run()
        process.waitUntilExit()
        let output = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(process.terminationStatus == 0, "\(output.suffix(600))")
        #expect(output.contains("verified"))
    }
}
