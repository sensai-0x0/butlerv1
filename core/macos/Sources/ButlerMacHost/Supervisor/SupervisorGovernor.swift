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
    }

    /// The promotion in force, kept so a restart and a rollback know which bundle files to use.
    public struct ActiveDeployment: Codable, Equatable, Sendable {
        public let deploymentId: String
        public let proposalId: String
        public let deployedVersion: String
        public let rollbackTarget: String
    }

    static let activeKey = "butler.supervisor.activeDeployment"
    static let bundleKey = "butler.supervisor.runningBundle"
    static let approvalKeyAccount = "butler.supervisor.approval"

    @Published public private(set) var pending: [SupervisorProposalSummary] = []
    @Published public private(set) var active: ActiveDeployment?
    @Published public private(set) var reviewRequests = 0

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
        pending = (try? await connected().proposals(status: "awaiting_approval")) ?? []
    }

    public func detail(_ id: String) async throws -> SupervisorProposalDetail {
        try await connected().proposal(id: id)
    }

    // MARK: Deciding

    /// Approve, reject or ask for changes. Returns the proposal's status afterwards.
    @discardableResult
    public func decide(_ proposal: SupervisorProposalDetail, decision: String, rationale: String = "") async throws -> String {
        let client = try connected()
        guard proposal.status == "awaiting_approval" else { throw Failure.notAwaitingApproval }
        guard proposal.approvalClass != "repo" else { throw Failure.repoProposal }
        if decision == "approved", proposal.isBundle, proposal.passedExperiment == nil { throw Failure.noPassingExperiment }
        let authentication = try await authenticator.authenticate(reason: ButlerCopy.supervisorApprovalReason(title: proposal.title))
        let approval = try SupervisorApprovalSigner.sign(
            proposal: proposal, decision: decision, rationale: rationale, decidedAt: now(), ttlHours: 24,
            authentication: authentication, privateKey: try await approvalKey())
        var status = try await client.record(approval) ?? decision
        if decision == "approved" {
            if proposal.isBundle {
                status = try await promote(proposal, approval: approval, client: client)
            } else if proposal.approvalClass == "memory.lifecycle" {
                let outcome = try await client.applyMemory(proposalID: proposal.id)
                guard outcome.applied else { throw Failure.recordRefused(outcome.reason) }
                status = "accepted"
            }
        }
        await refresh()
        return status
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

    private func promote(_ proposal: SupervisorProposalDetail, approval: SupervisorApprovalDecision,
                         client: SupervisorClient) async throws -> String {
        guard let candidate = proposal.candidateBundleVersion,
              let previous = active?.deployedVersion ?? proposal.baselineBundleVersion else { throw Failure.noPassingExperiment }
        _ = try write(try await client.bundle(version: candidate), version: candidate)
        _ = try write(try await client.bundle(version: previous), version: previous)
        let fallback = defaults.string(forKey: Self.bundleKey).map { String($0.dropLast(5)) }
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
                                      deployedVersion: candidate, rollbackTarget: previous))
            return status
        } catch {
            try? await run(fallback)  // never leave Butler on a bundle the Supervisor did not record
            throw error
        }
    }

    /// Restore the bundle the promotion replaced. `trigger` is "guardrail" (pre-authorised) or "manual".
    public func rollBack(trigger: String) async throws {
        guard let active else { throw Failure.nothingToRollBack }
        let client = try connected()
        try await run(active.rollbackTarget)
        let record = SupervisorDeploymentRecord(
            deploymentId: "dep-" + UUID().uuidString.lowercased(), workspaceId: store.supervisorWorkspaceID,
            proposalId: active.proposalId, proposalVersion: nil, approvalId: nil, approvedDiffHash: nil,
            action: "rollback", trigger: trigger, previousVersion: active.deployedVersion,
            deployedVersion: active.rollbackTarget, deployedAt: SupervisorApprovalSigner.timestamp(now()),
            healthStatus: "rolled_back", rollbackTarget: active.rollbackTarget, rollbackStatus: "completed")
        _ = try await client.record(record)
        remember(nil)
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
            await refresh()
            return .success(["status": .string("shown")])
        default:
            return .failure(SupervisorProtocolError(code: .notAllowed, message: "\(method) is not served", retryable: false))
        }
    }
}
