import ButlerCore
import CryptoKit
import Foundation

/// How the person proved it was them (ADR-0022). LocalAuthentication does not say which method was used, so
/// `biometry` means "the device has biometry and the policy allowed it", `password` means it does not.
public enum SupervisorAuthReference: String, Sendable {
    case biometry = "local_authentication:biometry"
    case password = "local_authentication:password"
    case testStub = "test_stub"
}

/// Builds and signs `ApprovalDecision`s (S7). Only Butler.app can: the private key lives in its Keychain and is
/// used only after LocalAuthentication. Timestamps are whole seconds, so the canonical payload Swift signs is
/// byte-for-byte what the Supervisor rebuilds and verifies.
public enum SupervisorApprovalSigner {
    public static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down)))
    }

    public static func sign(proposal: SupervisorProposalDetail, decision: String, rationale: String, decidedAt: Date,
                            ttlHours: Int, authentication: SupervisorAuthReference, workspaceID: String,
                            privateKey: Curve25519.Signing.PrivateKey) throws -> SupervisorApprovalDecision {
        let publicKey = privateKey.publicKey.rawRepresentation
        var approval = SupervisorApprovalDecision(
            approvalId: "apr-" + UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "").prefix(24),
            proposalId: proposal.id, proposalVersion: proposal.version, approvalClass: proposal.approvalClass,
            diffHash: proposal.diffHash, reviewerId: "person:local", reviewerRole: "owner", decision: decision,
            rationale: String(rationale.precomposedStringWithCanonicalMapping.prefix(1000)), decidedAt: timestamp(decidedAt),
            expiresAt: timestamp(decidedAt.addingTimeInterval(TimeInterval(ttlHours) * 3600)),
            authenticationReference: authentication.rawValue,
            signingKeyId: SupervisorApprovalKey.keyID(publicKey: publicKey), signature: "", workspaceId: workspaceID)
        approval.signature = try privateKey.signature(for: approval.signingPayload()).base64EncodedString()
        return approval
    }
}

/// The parts of a proposal the review sheet shows and governance needs, read defensively from the Supervisor's
/// (untrusted) `supervisor.proposal.show` result. Anything malformed makes the whole detail unreadable.
public struct SupervisorProposalDetail: Sendable, Equatable {
    public struct Change: Sendable, Equatable {
        public let op, path, value: String
        /// The value exactly as the Supervisor sent it (null when absent), for Swift's own candidate check.
        public let raw: JSONValue
    }
    public struct FindingSummary: Sendable, Equatable { public let title, status, epistemicStatus: String; public let confidence: Double }
    public struct Metric: Sendable, Equatable { public let name: String; public let baseline, candidate: Double }
    public struct Experiment: Sendable, Equatable {
        public let result: String
        public let proposalVersion: Int
        public let diffHash: String
        public let regressions: [String]
        public let metrics: [Metric]
        public let cases: Int
    }

    public let id: String
    public let version: Int
    public let title: String
    public let problem: String
    public let approvalClass: String
    public let status: String
    public let diffHash: String
    public let candidateBundleVersion: String?
    public let baselineBundleVersion: String?
    public let changes: [Change]
    public let benefits: [String]
    public let risks: [String]
    public let rollbackPlan: String
    public let confidence: Double
    public let findings: [FindingSummary]
    public let experiments: [Experiment]

    public var isBundle: Bool { approvalClass.hasPrefix("bundle.") }

    /// Swift refuses to promote without an experiment that passed for exactly this version and diff (AUTHORITY.md).
    public var passedExperiment: Experiment? {
        experiments.first { $0.result == "passed" && $0.proposalVersion == version && $0.diffHash == diffHash }
    }

    public init?(_ result: [String: JSONValue]) {
        guard case .object(let p)? = result["proposal"], let id = p["proposal_id"]?.stringValue,
              let version = p["version"]?.intValue, let title = p["title"]?.stringValue,
              let problem = p["problem_statement"]?.stringValue, let approvalClass = p["approval_class"]?.stringValue,
              let status = p["status"]?.stringValue, let diffHash = p["proposed_diff_hash"]?.stringValue,
              let rollback = p["rollback_plan"]?.stringValue, let confidence = p["confidence"]?.numberValue
        else { return nil }
        (self.id, self.version, self.title, self.problem) = (id, version, title, problem)
        (self.approvalClass, self.status, self.diffHash, self.rollbackPlan) = (approvalClass, status, diffHash, rollback)
        self.confidence = confidence
        candidateBundleVersion = p["candidate_bundle_version"]?.stringValue
        if case .object(let base)? = p["baseline_versions"] { baselineBundleVersion = base["bundle"]?.stringValue } else {
            baselineBundleVersion = nil
        }
        changes = Self.objects(p["proposed_changes"]).compactMap { c in
            guard let op = c["op"]?.stringValue, let path = c["path"]?.stringValue else { return nil }
            return Change(op: op, path: path, value: c["value"].map(Self.describe) ?? "", raw: c["value"] ?? .null)
        }
        benefits = Self.strings(p["expected_benefits"])
        risks = Self.strings(p["expected_risks"])
        findings = Self.objects(result["findings"]).compactMap { f in
            guard let title = f["title"]?.stringValue, let status = f["status"]?.stringValue,
                  let epistemic = f["epistemic_status"]?.stringValue, let confidence = f["confidence"]?.numberValue
            else { return nil }
            return FindingSummary(title: title, status: status, epistemicStatus: epistemic, confidence: confidence)
        }
        experiments = Self.objects(result["experiments"]).compactMap(Self.experiment)
    }

    static func experiment(_ e: [String: JSONValue]) -> Experiment? {
        guard let result = e["result"]?.stringValue, let version = e["proposal_version"]?.intValue,
              let diff = e["diff_hash"]?.stringValue, case .object(let base)? = e["baseline_metrics"],
              case .object(let candidate)? = e["candidate_metrics"], case .object(let manifest)? = e["reproducibility_manifest"]
        else { return nil }
        let metrics = base.keys.sorted().compactMap { name -> Metric? in
            guard let b = base[name]?.numberValue, let c = candidate[name]?.numberValue else { return nil }
            return Metric(name: name, baseline: b, candidate: c)
        }
        return Experiment(result: result, proposalVersion: version, diffHash: diff, regressions: strings(e["regressions"]),
                          metrics: metrics, cases: manifest["cases"]?.intValue ?? 0)
    }

    static func objects(_ value: JSONValue?) -> [[String: JSONValue]] {
        guard case .array(let items)? = value else { return [] }
        return items.prefix(64).compactMap { if case .object(let o) = $0 { o } else { nil } }
    }

    static func strings(_ value: JSONValue?) -> [String] {
        guard case .array(let items)? = value else { return [] }
        return items.prefix(16).compactMap(\.stringValue)
    }

    static func describe(_ value: JSONValue) -> String {
        let data = (try? SupervisorCanonical.encoder().encode(value)) ?? Data()
        return String(String(decoding: data, as: UTF8.self).prefix(300))
    }
}

public struct SupervisorProposalSummary: Sendable, Equatable, Identifiable {
    public let id: String
    public let version: Int
    public let title: String
    public let approvalClass: String
    public let status: String
}

extension JSONValue {
    var numberValue: Double? {
        switch self {
        case .int(let value): Double(value)
        case .double(let value): value
        default: nil
        }
    }
}

extension SupervisorClient {
    public func proposals(status: String? = nil) async throws -> [SupervisorProposalSummary] {
        let result = try await call("supervisor.proposals.list", params: status.map { ["status": .string($0)] } ?? [:])
        return SupervisorProposalDetail.objects(result["proposals"]).compactMap { p in
            guard let id = p["proposal_id"]?.stringValue, let version = p["version"]?.intValue,
                  let title = p["title"]?.stringValue, let approvalClass = p["approval_class"]?.stringValue,
                  let status = p["status"]?.stringValue else { return nil }
            return SupervisorProposalSummary(id: id, version: version, title: title, approvalClass: approvalClass, status: status)
        }
    }

    public func proposal(id: String) async throws -> SupervisorProposalDetail {
        guard let detail = SupervisorProposalDetail(try await call("supervisor.proposal.show", params: ["proposal_id": .string(id)]))
        else { throw SupervisorClientError.protocolViolation("proposal detail") }
        return detail
    }

    /// The proposal's status after the Supervisor verified and recorded the signed decision.
    public func record(_ approval: SupervisorApprovalDecision) async throws -> String? {
        let encoded = try JSONDecoder().decode(JSONValue.self, from: SupervisorCanonical.encoder().encode(approval))
        return try await call("supervisor.approval.record", params: ["approval": encoded])["status"]?.stringValue
    }

    public func record(_ deployment: SupervisorDeploymentRecord) async throws -> String? {
        let encoded = try JSONDecoder().decode(JSONValue.self, from: SupervisorCanonical.encoder().encode(deployment))
        return try await call("supervisor.deployment.record", params: ["deployment": encoded])["status"]?.stringValue
    }

    public func applyMemory(proposalID: String) async throws -> (applied: Bool, reason: String) {
        let result = try await call("supervisor.memory.apply", params: ["proposal_id": .string(proposalID)])
        guard case .bool(let applied)? = result["applied"], let reason = result["reason"]?.stringValue else {
            throw SupervisorClientError.protocolViolation("memory apply result")
        }
        return (applied, reason)
    }

    /// The bundle's canonical bytes, re-hashed here: the Supervisor is untrusted, the hash is the identity.
    public func bundle(version: String) async throws -> Data {
        let result = try await call("supervisor.bundle.get", params: ["bundle_version": .string(version)])
        guard let encoded = result["canonical_b64"]?.stringValue, let data = Data(base64Encoded: encoded),
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == version
        else { throw SupervisorClientError.protocolViolation("bundle bytes do not match their version") }
        return data
    }
}
