import ButlerCore
import Foundation

public enum SupervisorClientError: Error, Equatable, Sendable {
    case timeout
    case connectionLost
    case protocolViolation(String)
    case refused(code: String, message: String)
}

/// Request/reply over the Supervisor's stdio frames (S4). Replies are matched by `in_reply_to`; frames that are not
/// well-formed are ignored (the Supervisor is untrusted); a lost connection fails every pending call.
public actor SupervisorClient {
    public struct HelloInfo: Sendable, Equatable {
        public let supervisorVersion: String
        public let storeRevision: String
    }

    public struct IngestOutcome: Sendable, Equatable {
        public let accepted: Int
        public let duplicates: Int
        public let deadLettered: Int
    }

    private let transport: RuntimeTransport
    private var pending: [String: CheckedContinuation<[String: JSONValue], Error>] = [:]
    private var reader: Task<Void, Never>?
    private var counter = 0
    private var lost = false

    public init(transport: RuntimeTransport) {
        self.transport = transport
    }

    public func start() {
        guard reader == nil else { return }
        reader = Task { [transport] in
            do {
                for try await body in transport.inbound { await self.receive(body) }
            } catch {}
            await self.connectionClosed()
        }
    }

    private func receive(_ body: Data) {
        guard let envelope = try? SupervisorCanonical.decoder().decode(SupervisorEnvelope.self, from: body),
              envelope.isWellFormed, envelope.method == nil, let replyTo = envelope.inReplyTo,
              let continuation = pending.removeValue(forKey: replyTo) else { return }
        if let error = envelope.error {
            continuation.resume(throwing: SupervisorClientError.refused(code: error.code.rawValue, message: error.message))
        } else {
            continuation.resume(returning: envelope.result ?? [:])
        }
    }

    private func connectionClosed() {
        lost = true
        let waiting = pending
        pending.removeAll()
        for continuation in waiting.values { continuation.resume(throwing: SupervisorClientError.connectionLost) }
    }

    public func call(_ method: String, params: [String: JSONValue] = [:], timeout: Duration = .seconds(30)) async throws
        -> [String: JSONValue] {
        guard !lost else { throw SupervisorClientError.connectionLost }
        counter += 1
        let id = "b-\(counter)"
        let envelope = SupervisorEnvelope(id: id, method: method, params: params)
        let body = try SupervisorCanonical.encoder().encode(envelope)
        let timer = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            await self?.expire(id)
        }
        defer { timer.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            Task {
                do { try await transport.send(body) } catch { self.fail(id, SupervisorClientError.connectionLost) }
            }
        }
    }

    private func expire(_ id: String) { fail(id, SupervisorClientError.timeout) }

    private func fail(_ id: String, _ error: Error) {
        pending.removeValue(forKey: id)?.resume(throwing: error)
    }

    // MARK: Typed calls

    public func hello(storeKey: Data, approvalPublicKey: Data, workspaceID: String, mode: String, policySHA256: String,
                      hostVersion: String) async throws -> HelloInfo {
        let result = try await call("supervisor.hello", params: [
            "protocol_version": .int(SupervisorEnvelope.protocolVersion), "host_version": .string(hostVersion),
            "workspace_id": .string(workspaceID), "mode": .string(mode), "policy_sha256": .string(policySHA256),
            "store_key_b64": .string(storeKey.base64EncodedString()),
            "approval_public_key_b64": .string(approvalPublicKey.base64EncodedString()),
        ], timeout: .seconds(120))  // the first run may build the environment and migrate the store
        guard case .string(let version)? = result["supervisor_version"], case .string(let revision)? = result["store_revision"]
        else { throw SupervisorClientError.protocolViolation("hello result") }
        return HelloInfo(supervisorVersion: version, storeRevision: revision)
    }

    public func ingest(_ events: [SupervisorEvent]) async throws -> IngestOutcome {
        let encoded = try SupervisorCanonical.encoder().encode(events)
        let raw = try JSONDecoder().decode([JSONValue].self, from: encoded)
        let result = try await call("supervisor.ingest", params: ["events": .array(raw)])
        guard let accepted = result["accepted"]?.intValue, let duplicates = result["duplicates"]?.intValue,
              let dead = result["dead_lettered"]?.intValue, accepted + duplicates + dead == events.count
        else { throw SupervisorClientError.protocolViolation("ingest result") }
        return IngestOutcome(accepted: accepted, duplicates: duplicates, deadLettered: dead)
    }

    public func status() async throws -> [String: JSONValue] {
        try await call("supervisor.status")
    }

    public func shutdown() async {
        _ = try? await call("supervisor.shutdown", timeout: .seconds(5))
        await transport.close()
    }
}
