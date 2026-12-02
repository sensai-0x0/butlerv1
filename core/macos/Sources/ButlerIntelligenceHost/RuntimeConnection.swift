import ButlerCore
import Foundation
import os

private let connectionLogger = Logger(subsystem: "com.metacogna.butler", category: "runtime")

public enum RuntimeHostError: Error, Equatable, Sendable {
    /// A typed error from the runtime or the provider behind it.
    case runtime(RuntimeErrorPayload)
    case timeout
    case connectionLost
    /// The context changed (generation bump); the result may not render or act.
    case staleGeneration
    case protocolViolation(String)
    case notRunning
}

/// Answers `host.*` calls from the runtime. Throw `RuntimeHostError.runtime(_)` for a typed
/// refusal; any other error becomes `internal`. Swift stays the authority (ADR-0001).
public protocol RuntimeHostHandler: Sendable {
    func handle(method: RuntimeMethod, params: [String: JSONValue]) async throws -> [String: JSONValue]
}

/// Default until the credential/permission brokers land (P3): refuse every host call.
public struct DenyAllHostHandler: RuntimeHostHandler {
    public init() {}
    public func handle(method: RuntimeMethod, params: [String: JSONValue]) async throws -> [String: JSONValue] {
        throw RuntimeHostError.runtime(RuntimeErrorPayload(code: .policyDenied, message: "Butler's settings don't allow this request."))
    }
}

/// One live channel to a runtime process: correlation, streaming, deadlines, cancellation,
/// and generation-based invalidation of stale model work.
public actor RuntimeConnection {
    private enum Pending {
        case unary(CheckedContinuation<[String: JSONValue], Error>, generation: Int?)
        case stream(AsyncThrowingStream<RuntimeModelEvent, Error>.Continuation, generation: Int)
    }

    private let transport: RuntimeTransport
    private let hostHandler: RuntimeHostHandler
    private var pending: [String: Pending] = [:]
    private var timers: [String: Task<Void, Never>] = [:]
    private var readTask: Task<Void, Never>?
    private var closeWaiters: [CheckedContinuation<Void, Never>] = []
    public private(set) var generation = 0
    public private(set) var droppedFrames = 0
    public private(set) var isOpen = true

    public init(transport: RuntimeTransport, hostHandler: RuntimeHostHandler = DenyAllHostHandler()) {
        self.transport = transport
        self.hostHandler = hostHandler
    }

    public func start() {
        guard readTask == nil else { return }
        let inbound = transport.inbound
        readTask = Task { [weak self] in
            do {
                for try await body in inbound { await self?.receive(body) }
                await self?.connectionEnded()
            } catch {
                await self?.connectionEnded()
            }
        }
    }

    /// Resumes when the channel has closed (EOF, framing error, or `close()`).
    public func waitUntilClosed() async {
        guard isOpen else { return }
        await withCheckedContinuation { closeWaiters.append($0) }
    }

    // MARK: - Typed calls

    public func hello(hostVersion: String, timeout: Duration) async throws -> RuntimeHelloResult {
        let params: [String: JSONValue] = [
            "supportedVersions": .array(RuntimeProtocol.supportedVersions.map { .int($0) }),
            "host": .object(["app": .string("butler-macos"), "version": .string(hostVersion)]),
        ]
        let result = try await request(.hello, params: params, timeout: timeout)
        return try RuntimeEnvelopeCodec.decodeResult(RuntimeHelloResult.self, from: result)
    }

    public func ping(timeout: Duration) async throws {
        _ = try await request(.ping, params: [:], timeout: timeout)
    }

    public func shutdown(timeout: Duration) async throws {
        _ = try await request(.shutdown, params: [:], timeout: timeout)
    }

    public func generate(_ modelRequest: RuntimeModelRequest, timeout: Duration) async throws -> RuntimeModelResponse {
        let params: [String: JSONValue] = ["request": try RuntimeEnvelopeCodec.jsonValue(modelRequest)]
        let result = try await request(.generate, params: params, timeout: timeout, generation: generation)
        guard case .object(let response)? = result["response"] else {
            throw RuntimeHostError.protocolViolation("missing response")
        }
        return try RuntimeEnvelopeCodec.decodeResult(RuntimeModelResponse.self, from: response)
    }

    /// Streams deltas and ends with `.done(response)`. Terminating the consumer cancels the request.
    public func stream(_ modelRequest: RuntimeModelRequest, timeout: Duration) -> AsyncThrowingStream<RuntimeModelEvent, Error> {
        let id = UUID().uuidString
        let (stream, continuation) = AsyncThrowingStream<RuntimeModelEvent, Error>.makeStream()
        guard isOpen else {
            continuation.finish(throwing: RuntimeHostError.connectionLost)
            return stream
        }
        pending[id] = .stream(continuation, generation: generation)
        continuation.onTermination = { [weak self] termination in
            if case .cancelled = termination { Task { await self?.cancel(requestId: id) } }
        }
        let params: [String: JSONValue]
        do {
            params = ["request": try RuntimeEnvelopeCodec.jsonValue(modelRequest)]
        } catch {
            fail(id, with: RuntimeHostError.protocolViolation("request is not encodable"))
            return stream
        }
        armTimer(id: id, timeout: timeout)
        Task { await self.sendRequest(id: id, method: .stream, params: params, timeout: timeout) }
        return stream
    }

    /// Cancels an in-flight request locally and asks the runtime to stop it.
    public func cancel(requestId: String) async {
        guard pending[requestId] != nil else { return }
        fail(requestId, with: CancellationError())
        await sendCancel(targetId: requestId)
    }

    /// Context changed: every model call started under an older generation is cancelled and
    /// can no longer deliver results (repo invariant: stale work may finish but cannot render).
    @discardableResult
    public func bumpGeneration() async -> Int {
        generation += 1
        let stale = pending.compactMap { id, entry -> String? in
            switch entry {
            case .stream(_, let g) where g < generation: return id
            case .unary(_, let g?) where g < generation: return id
            default: return nil
            }
        }
        for id in stale {
            fail(id, with: RuntimeHostError.staleGeneration)
            await sendCancel(targetId: id)
        }
        return generation
    }

    public func close() async {
        await transport.close()
        connectionEnded()
    }

    // MARK: - Requests

    func request(_ method: RuntimeMethod, params: [String: JSONValue], timeout: Duration, generation: Int? = nil) async throws -> [String: JSONValue] {
        guard isOpen else { throw RuntimeHostError.connectionLost }
        let id = UUID().uuidString
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending[id] = .unary(continuation, generation: generation)
                armTimer(id: id, timeout: timeout)
                Task { await self.sendRequest(id: id, method: method, params: params, timeout: timeout) }
            }
        } onCancel: {
            Task { await self.cancel(requestId: id) }
        }
    }

    private func sendRequest(id: String, method: RuntimeMethod, params: [String: JSONValue], timeout: Duration) async {
        guard pending[id] != nil else { return }
        let deadlineMs = Int(timeout.components.seconds * 1000 + timeout.components.attoseconds / 1_000_000_000_000_000)
        let frame = RuntimeEnvelopeCodec.request(id: id, method: method, params: params, deadlineMs: deadlineMs)
        do {
            try await send(frame)
        } catch {
            fail(id, with: RuntimeHostError.protocolViolation("could not send \(method.rawValue)"))
        }
    }

    private func sendCancel(targetId: String) async {
        let frame = RuntimeEnvelopeCodec.request(id: UUID().uuidString, method: .cancel, params: ["targetId": .string(targetId)])
        try? await send(frame)
    }

    private func send(_ frame: JSONValue) async throws {
        let body = try JSONEncoder().encode(frame)
        try await transport.send(body)
    }

    private func armTimer(id: String, timeout: Duration) {
        timers[id] = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            await self?.expire(id)
        }
    }

    private func expire(_ id: String) async {
        guard pending[id] != nil else { return }
        fail(id, with: RuntimeHostError.timeout)
        await sendCancel(targetId: id)
    }

    private func fail(_ id: String, with error: Error) {
        timers.removeValue(forKey: id)?.cancel()
        switch pending.removeValue(forKey: id) {
        case .unary(let continuation, _): continuation.resume(throwing: error)
        case .stream(let continuation, _): continuation.finish(throwing: error)
        case nil: break
        }
    }

    // MARK: - Inbound

    private func receive(_ body: Data) async {
        let frame: RuntimeInboundFrame
        do {
            frame = try RuntimeEnvelopeCodec.decode(body)
        } catch {
            droppedFrames += 1
            connectionLogger.error("runtime frame rejected (\(body.count, privacy: .public) bytes)")
            return
        }
        switch frame {
        case let .request(id, method, params):
            Task { await self.serveHostRequest(id: id, method: method, params: params) }
        case let .response(_, inReplyTo, result):
            deliverResult(inReplyTo, result)
        case let .error(_, inReplyTo, error):
            guard let inReplyTo, pending[inReplyTo] != nil else { droppedFrames += 1; return }
            fail(inReplyTo, with: RuntimeHostError.runtime(error))
        case let .event(_, inReplyTo, event):
            guard case .stream(let continuation, _) = pending[inReplyTo] else { droppedFrames += 1; return }
            continuation.yield(event)
        }
    }

    private func deliverResult(_ id: String, _ result: [String: JSONValue]) {
        timers.removeValue(forKey: id)?.cancel()
        switch pending.removeValue(forKey: id) {
        case .unary(let continuation, _):
            continuation.resume(returning: result)
        case .stream(let continuation, _):
            if case .object(let raw)? = result["response"],
               let response = try? RuntimeEnvelopeCodec.decodeResult(RuntimeModelResponse.self, from: raw) {
                continuation.yield(.done(response))
                continuation.finish()
            } else {
                continuation.finish(throwing: RuntimeHostError.protocolViolation("stream result has no response"))
            }
        case nil:
            droppedFrames += 1
        }
    }

    private func serveHostRequest(id: String, method: RuntimeMethod, params: [String: JSONValue]) async {
        let reply: JSONValue
        do {
            guard method.isHostMethod else {
                throw RuntimeHostError.runtime(RuntimeErrorPayload(code: .invalidRequest, message: "That method is served by the runtime."))
            }
            let result = try await hostHandler.handle(method: method, params: params)
            reply = RuntimeEnvelopeCodec.result(inReplyTo: id, result: result)
        } catch RuntimeHostError.runtime(let payload) {
            reply = (try? RuntimeEnvelopeCodec.error(inReplyTo: id, error: payload)) ?? .null
        } catch {
            let payload = RuntimeErrorPayload(code: .internal, message: "Butler for Mac could not answer.")
            reply = (try? RuntimeEnvelopeCodec.error(inReplyTo: id, error: payload)) ?? .null
        }
        try? await send(reply)
    }

    private func connectionEnded() {
        guard isOpen else { return }
        isOpen = false
        for id in Array(pending.keys) { fail(id, with: RuntimeHostError.connectionLost) }
        for waiter in closeWaiters { waiter.resume() }
        closeWaiters.removeAll()
    }
}
