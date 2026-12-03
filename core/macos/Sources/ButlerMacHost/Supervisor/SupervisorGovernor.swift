import ButlerCore
import ButlerIntelligenceHost
import CryptoKit
import Foundation
import LocalAuthentication

/// Proves the person is present before Butler signs anything (ADR-0022).
public protocol ApprovalAuthenticator: Sendable {
    func authenticate(reason: String) async throws -> SupervisorAuthReference
}

/// Touch ID, or the Mac password when there is no biometry or the person chooses it.
public struct LocalApprovalAuthenticator: ApprovalAuthenticator {
    public init() {}

    public func authenticate(reason: String) async throws -> SupervisorAuthReference {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            throw SupervisorGovernor.Failure.authenticationUnavailable
        }
        try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        return context.biometryType == .none ? .password : .biometry
    }
}

/// What the governor needs from the runtime: run another bundle, or the default.
public protocol BundleRuntime: AnyObject {
    @MainActor func useBundle(_ url: URL?) async throws
    /// What the running runtime reported at hello: the only baseline Butler trusts (nil while it is not running).
    @MainActor var activeBundleVersion: String? { get }
}

extension IntelligenceRuntimeController: BundleRuntime {}

/// Governance for the Supervisor's proposals (S7): the only place Butler approves, promotes or rolls back.
///
/// The Supervisor proposes and verifies; this decides and acts. An approval needs the person present (Touch ID or
/// the Mac password) and is signed with a Keychain key the Supervisor never sees. A bundle is promoted only with an
/// experiment that passed for exactly that proposal version and diff; its bytes are re-hashed before use; the
/// runtime restarts on it, and if anything fails the previous bundle is restored. Rollback was authorised with the
/// approval, so a guardrail breach can trigger it without asking again.
@MainActor
public final class SupervisorGovernor: ObservableObject {
    public enum Failure: Error, Equatable {
        case notAwaitingApproval, repoProposal, noPassingExperiment, noApprovalKey, notConnected
        case authenticationUnavailable, nothingToRollBack, recordRefused(String)
        /// The runtime is not running, so Butler cannot tell what a change would replace.
        case runtimeNotReady
        /// The proposal was drafted against a different bundle from the one Butler runs.
        case draftedForAnotherSetup
        /// The candidate is not exactly the baseline with the changes shown (THREAT-MODEL T7).
        case candidateDoesNotMatch
        /// The change reaches outside what its approval class may change (AUTHORITY.md, policy.json).
        case outsideItsScope
    }

    /// The promotion in force, kept so a restart and a rollback know which bundle files to use.
    public struct ActiveDeployment: Codable, Equatable, Sendable {
        public let deploymentId: String
        public let proposalId: String
        public let deployedVersion: String
        public let rollbackTarget: String
        /// The runtime ran its built-in default before the promotion, so a rollback restarts it on the default.
        public var rollbackToDefault: Bool?
    }

    /// The bytes Swift checked itself before signing: what runs on promotion and what a rollback restores.
    struct VerifiedCandidate {
        let baselineVersion: String
        let baseline: Data
        let candidateVersion: String
        let candidate: Data
    }

    static let activeKey = "butler.supervisor.activeDeployment"
    /// A rollback made while the Supervisor was off, reported to it when it is back.
    static let unreportedRollbackKey = "butler.supervisor.unreportedRollback"
    static let bundleKey = "butler.supervisor.runningBundle"
    static let approvalKeyAccount = "butler.supervisor.approval"

    @Published public private(set) var pending: [SupervisorProposalSummary] = []
    @Published public private(set) var active: ActiveDeployment?
    @Published public private(set) var reviewRequests = 0
    /// The Supervisor asked the person to look at a change; cleared when they open one. The visible cue for
    /// `host.approval.request`.
    @Published public private(set) var reviewAsked = false

    private let store: EncryptedStore
    private let keychain: KeychainService
    private let authenticator: ApprovalAuthenticator
    private weak var runtime: BundleRuntime?
    private let bundleDirectory: URL
    private let defaults: UserDefaults
    private let now: () -> Date
    var client: () -> SupervisorClient?

    public init(store: EncryptedStore, keychain: KeychainService, runtime: BundleRuntime?,
                authenticator: ApprovalAuthenticator = LocalApprovalAuthenticator(),
                bundleDirectory: URL = SupervisorGovernor.defaultBundleDirectory, defaults: UserDefaults = .standard,
                now: @escaping () -> Date = Date.init, client: @escaping () -> SupervisorClient? = { nil }) {
        self.store = store
        self.keychain = keychain
        self.runtime = runtime
        self.authenticator = authenticator
        self.bundleDirectory = bundleDirectory
        self.defaults = defaults
        self.now = now
        self.client = client
        if let data = defaults.data(forKey: Self.activeKey) {
            active = try? JSONDecoder().decode(ActiveDeployment.self, from: data)
        }
    }

    public nonisolated static var defaultBundleDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Butler/Bundles")
    }

    /// The bundle file the runtime should run after a relaunch (nil: the built-in default).
    public var runningBundle: URL? {
        defaults.string(forKey: Self.bundleKey).map { bundleDirectory.appendingPathComponent($0) }
    }

    private func connected() throws -> SupervisorClient {
        guard let client = client() else { throw Failure.notConnected }
        return client
    }

    public func refresh() async {
        try? await reportUnreportedRollback()
        guard let waiting = try? await connected().proposals(status: "awaiting_approval") else {
            pending = []
            return  // a cue the Supervisor raised stays up until the list can be read
        }
        pending = waiting
        if waiting.isEmpty { reviewAsked = false }
    }

    public func detail(_ id: String) async throws -> SupervisorProposalDetail {
        reviewAsked = false
        return try await connected().proposal(id: id)
    }

    /// A rollback made while the Supervisor was off, if one is still waiting to be reported.
    public var hasUnreportedRollback: Bool { defaults.data(forKey: Self.unreportedRollbackKey) != nil }

    /// Tell the Supervisor about a rollback it missed. Until it knows, it would judge new changes against the bundle
    /// Butler no longer runs, so deciding waits for this.
    func reportUnreportedRollback() async throws {
        guard let data = defaults.data(forKey: Self.unreportedRollbackKey) else { return }
        guard let record = try? JSONDecoder().decode(SupervisorDeploymentRecord.self, from: data) else {
            defaults.removeObject(forKey: Self.unreportedRollbackKey)  // unreadable: nothing could ever send it
            return
        }
        do {
            _ = try await connected().record(record)
        } catch SupervisorClientError.refused(let code, _) where code == "not_allowed" || code == "not_found" {
            // It cannot take this record (it already knows, or never saw the promotion): Butler's bundle is what
            // runs either way, and a new change is checked against it before signing, so stop retrying.
        }
        defaults.removeObject(forKey: Self.unreportedRollbackKey)
    }

    // MARK: Deciding

    /// Approve, reject or ask for changes. Returns the proposal's status afterwards.
    @discardableResult
    public func decide(_ proposal: SupervisorProposalDetail, decision: String, rationale: String = "") async throws -> String {
        let client = try connected()
        try await reportUnreportedRollback()
        guard proposal.status == "awaiting_approval" else { throw Failure.notAwaitingApproval }
        guard proposal.approvalClass != "repo" else { throw Failure.repoProposal }
        if decision == "approved", proposal.isBundle, proposal.passedExperiment == nil { throw Failure.noPassingExperiment }
        var verified: VerifiedCandidate?
        if decision == "approved", proposal.isBundle { verified = try await verify(proposal, client: client) }
        let authentication = try await authenticator.authenticate(reason: ButlerCopy.supervisorApprovalReason(title: proposal.title))
        let approval = try SupervisorApprovalSigner.sign(
            proposal: proposal, decision: decision, rationale: rationale, decidedAt: now(), ttlHours: 24,
            authentication: authentication, workspaceID: store.supervisorWorkspaceID, privateKey: try await approvalKey())
        var status = try await client.record(approval) ?? decision
        if decision == "approved" {
            if let verified {
                status = try await promote(proposal, verified: verified, approval: approval, client: client)
            } else if proposal.approvalClass == "memory.lifecycle" {
                let outcome = try await client.applyMemory(proposalID: proposal.id)
                guard outcome.applied else { throw Failure.recordRefused(outcome.reason) }
                status = "accepted"
            }
        }
        await refresh()
        return status
    }

    /// Swift's own check, before Touch ID: the proposal starts from the bundle Butler actually runs, and the
    /// candidate is exactly that bundle with the changes the sheet shows. Bundle bytes are re-hashed on fetch.
    func verify(_ proposal: SupervisorProposalDetail, client: SupervisorClient) async throws -> VerifiedCandidate {
        guard let running = runtime?.activeBundleVersion else { throw Failure.runtimeNotReady }
        guard proposal.baselineBundleVersion == running else { throw Failure.draftedForAnotherSetup }
        guard let candidate = proposal.candidateBundleVersion else { throw Failure.candidateDoesNotMatch }
        let baselineBytes = try await client.bundle(version: running)
        let candidateBytes = try await client.bundle(version: candidate)
        do {
            try SupervisorCandidateCheck.verify(baseline: baselineBytes, candidate: candidateBytes, baselineVersion: running,
                                                diffHash: proposal.diffHash, changes: proposal.changes)
        } catch {
            throw Failure.candidateDoesNotMatch
        }
        guard SupervisorCandidateCheck.scopeProblem(approvalClass: proposal.approvalClass, baseline: baselineBytes,
                                                    candidate: candidateBytes) == nil else {
            throw Failure.outsideItsScope
        }
        return VerifiedCandidate(baselineVersion: running, baseline: baselineBytes, candidateVersion: candidate,
                                 candidate: candidateBytes)
    }

    private func approvalKey() async throws -> Curve25519.Signing.PrivateKey {
        guard let stored = try await keychain.loadSecret(account: Self.approvalKeyAccount),
              let raw = Data(base64Encoded: stored), raw.count == 32 else { throw Failure.noApprovalKey }
        return try Curve25519.Signing.PrivateKey(rawRepresentation: raw)
    }

    // MARK: Promotion and rollback

    private func write(_ bytes: Data, version: String) throws -> URL {
        try FileManager.default.createDirectory(at: bundleDirectory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let url = bundleDirectory.appendingPathComponent("\(version).json")
        try bytes.write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return url
    }

    private func run(_ version: String?) async throws {
        let url = version.map { bundleDirectory.appendingPathComponent("\($0).json") }
        try await runtime?.useBundle(url)
        defaults.set(version.map { "\($0).json" }, forKey: Self.bundleKey)
    }

    private func promote(_ proposal: SupervisorProposalDetail, verified: VerifiedCandidate,
                         approval: SupervisorApprovalDecision, client: SupervisorClient) async throws -> String {
        let candidate = verified.candidateVersion
        let previous = verified.baselineVersion  // what the runtime reported running, never the Supervisor's claim
        let fallback = defaults.string(forKey: Self.bundleKey).map { String($0.dropLast(5)) }
        _ = try write(verified.candidate, version: candidate)
        if fallback != nil { _ = try write(verified.baseline, version: previous) }
        let record = SupervisorDeploymentRecord(
            deploymentId: "dep-" + UUID().uuidString.lowercased(), workspaceId: store.supervisorWorkspaceID,
            proposalId: proposal.id, proposalVersion: proposal.version, approvalId: approval.approvalId,
            approvedDiffHash: approval.diffHash, action: "promote", trigger: "approval", previousVersion: previous,
            deployedVersion: candidate, deployedAt: SupervisorApprovalSigner.timestamp(now()), healthStatus: "pending",
            rollbackTarget: previous)
        do {
            try await run(candidate)
            let status = try await client.record(record) ?? "monitoring"
            remember(ActiveDeployment(deploymentId: record.deploymentId, proposalId: proposal.id,
                                      deployedVersion: candidate, rollbackTarget: previous,
                                      rollbackToDefault: fallback == nil))
            return status
        } catch {
            try? await run(fallback)  // never leave Butler on a bundle the Supervisor did not record
            throw error
        }
    }

    /// Restore the bundle the promotion replaced. `trigger` is "guardrail" (pre-authorised) or "manual".
    /// Works with the Supervisor off too: Butler restores the bundle at once and reports the rollback when the
    /// Supervisor is back (`reportUnreportedRollback`), so a person can always undo a running change.
    public func rollBack(trigger: String) async throws {
        guard let active else { throw Failure.nothingToRollBack }
        try await run(active.rollbackToDefault == true ? nil : active.rollbackTarget)
        let record = SupervisorDeploymentRecord(
            deploymentId: "dep-" + UUID().uuidString.lowercased(), workspaceId: store.supervisorWorkspaceID,
            proposalId: active.proposalId, proposalVersion: nil, approvalId: nil, approvedDiffHash: nil,
            action: "rollback", trigger: trigger, previousVersion: active.deployedVersion,
            deployedVersion: active.rollbackTarget, deployedAt: SupervisorApprovalSigner.timestamp(now()),
            healthStatus: "rolled_back", rollbackTarget: active.rollbackTarget, rollbackStatus: "completed")
        defaults.set(try JSONEncoder().encode(record), forKey: Self.unreportedRollbackKey)
        remember(nil)  // Butler no longer runs it, whether or not the Supervisor has heard yet
        try? await reportUnreportedRollback()
    }

    private func remember(_ deployment: ActiveDeployment?) {
        active = deployment
        defaults.set(deployment.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.activeKey)
    }

    // MARK: The Supervisor's requests

    public func handle(method: String, params: [String: JSONValue]) async -> Result<[String: JSONValue], SupervisorProtocolError> {
        switch method {
        case "host.rollback.request":
            guard let id = params["deployment_id"]?.stringValue, id == active?.deploymentId else {
                return .success(["status": .string("refused")])
            }
            do {
                try await rollBack(trigger: "guardrail")
                return .success(["status": .string("accepted")])
            } catch {
                return .success(["status": .string("refused")])
            }
        case "host.approval.request":
            reviewRequests += 1
            reviewAsked = true
            await refresh()
            return .success(["status": .string("shown")])
        default:
            return .failure(SupervisorProtocolError(code: .notAllowed, message: "\(method) is not served", retryable: false))
        }
    }
}
