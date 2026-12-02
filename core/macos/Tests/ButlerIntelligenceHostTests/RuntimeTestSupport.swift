import ButlerCore
@testable import ButlerIntelligenceHost
import Foundation

/// Host-side transport whose peer is driven by a test (or a `ScriptedRuntime`).
final class InMemoryTransport: RuntimeTransport, @unchecked Sendable {
    let inbound: AsyncThrowingStream<Data, Error>
    let sentToRuntime: AsyncStream<Data>
    private let toHost: AsyncThrowingStream<Data, Error>.Continuation
    private let toRuntime: AsyncStream<Data>.Continuation
    private let lock = NSLock()
    private var closed = false

    init() {
        (inbound, toHost) = AsyncThrowingStream<Data, Error>.makeStream()
        (sentToRuntime, toRuntime) = AsyncStream<Data>.makeStream()
    }

    func send(_ body: Data) async throws {
        _ = try LengthPrefixedFrame.encode(body: body)  // same size rule as the pipe transport
        guard !lock.withLock({ closed }) else { throw RuntimeTransportError.closed }
        toRuntime.yield(body)
    }

    func close() async { finish() }

    // Runtime side
    func deliver(_ frame: JSONValue) throws { toHost.yield(try JSONEncoder().encode(frame)) }
    func deliverRaw(_ body: Data) { toHost.yield(body) }
    func fail(_ error: Error) { toHost.finish(throwing: error) }

    func finish() {
        lock.withLock { closed = true }
        toHost.finish()
        toRuntime.finish()
    }
}

/// A scripted runtime that speaks the protocol from the other end of an `InMemoryTransport`.
actor ScriptedRuntime {
    struct Script: Sendable {
        var helloVersion = 1
        var rejectHello: RuntimeErrorCode?
        var streamWords = ["Hello", " there"]
        var eventDelay: Duration = .zero
        var silent = false
        var credentialProbe = false
    }

    let transport: InMemoryTransport
    let script: Script
    private(set) var received: [(method: RuntimeMethod, params: [String: JSONValue])] = []
    private(set) var hostReplies: [RuntimeInboundFrame] = []
    private var streams: [String: Task<Void, Never>] = [:]
    private(set) var lastID: String?

    init(transport: InMemoryTransport, script: Script = Script()) {
        self.transport = transport
        self.script = script
    }

    func run() async {
        for await body in transport.sentToRuntime {
            guard let frame = try? RuntimeEnvelopeCodec.decode(body) else { continue }
            switch frame {
            case let .request(id, method, params):
                received.append((method, params))
                if method == .stream || method == .generate { lastID = id }
                await handle(id: id, method: method, params: params)
            default:
                hostReplies.append(frame)
            }
        }
    }

    func methods() -> [RuntimeMethod] { received.map(\.method) }

    func cancelTargets() -> [String] {
        received.filter { $0.method == .cancel }.compactMap { $0.params["targetId"]?.stringValue }
    }

    private func reply(_ id: String, _ result: [String: JSONValue]) {
        try? transport.deliver(RuntimeEnvelopeCodec.result(inReplyTo: id, result: result))
    }

    private func replyError(_ id: String, _ code: RuntimeErrorCode) {
        let payload = RuntimeErrorPayload(code: code, message: "scripted \(code.rawValue)", retryable: code == .providerRateLimited)
        try? transport.deliver(RuntimeEnvelopeCodec.error(inReplyTo: id, error: payload))
    }

    private func handle(id: String, method: RuntimeMethod, params: [String: JSONValue]) async {
        if script.silent { return }
        switch method {
        case .hello:
            if let code = script.rejectHello { return replyError(id, code) }
            reply(id, ["protocolVersion": .int(script.helloVersion), "runtimeVersion": .string("0.1.0-test"),
                       "capabilities": .array([])])
        case .ping, .shutdown:
            reply(id, ["ok": .bool(true)])
            if method == .shutdown { transport.finish() }
        case .generate:
            if script.credentialProbe {
                try? transport.deliver(RuntimeEnvelopeCodec.request(id: "probe-1", method: .credentialsGet,
                                                                     params: ["provider": .string("anthropic")]))
                try? await Task.sleep(for: .milliseconds(50))  // keep the call pending while the host answers
            }
            reply(id, ["response": Self.response(text: script.streamWords.joined(), requestId: Self.requestId(params))])
        case .stream:
            let requestId = Self.requestId(params)
            streams[id] = Task { await self.emitStream(id, requestId: requestId) }
        case .cancel:
            let target = params["targetId"]?.stringValue ?? ""
            let found = streams.removeValue(forKey: target)
            found?.cancel()
            reply(id, ["cancelled": .bool(found != nil)])
            if found != nil { replyError(target, .cancelled) }
        default:
            replyError(id, .invalidRequest)
        }
    }

    private func emitStream(_ id: String, requestId: String) async {
        for word in script.streamWords {
            if script.eventDelay > .zero { try? await Task.sleep(for: script.eventDelay) }
            if Task.isCancelled { return }
            try? transport.deliver(.object([
                "protocolVersion": .int(1), "id": .string(UUID().uuidString), "inReplyTo": .string(id),
                "event": .object(["type": .string("text_delta"), "text": .string(word)]),
            ]))
        }
        guard !Task.isCancelled else { return }
        streams[id] = nil
        reply(id, ["response": Self.response(text: script.streamWords.joined(), requestId: requestId)])
    }

    static func requestId(_ params: [String: JSONValue]) -> String {
        if case .object(let request)? = params["request"], let id = request["requestId"]?.stringValue { return id }
        return "unknown"
    }

    static func response(text: String, requestId: String) -> JSONValue {
        .object([
            "requestId": .string(requestId), "content": .string(text), "structuredOutput": .null, "toolCalls": .array([]),
            "finishReason": .string("stop"), "usage": .object(["inputTokens": .int(1), "outputTokens": .int(2)]),
            "provider": .string("fake"), "model": .string("fake-1"),
        ])
    }
}

func makeConnection(_ script: ScriptedRuntime.Script = .init(), host: RuntimeHostHandler = DenyAllHostHandler(),
                    eventLimit: Int = RuntimeConnection.maxEventsPerStream)
    async -> (RuntimeConnection, ScriptedRuntime, InMemoryTransport) {
    let transport = InMemoryTransport()
    let runtime = ScriptedRuntime(transport: transport, script: script)
    Task { await runtime.run() }
    let connection = RuntimeConnection(transport: transport, hostHandler: host, eventLimit: eventLimit)
    await connection.start()
    return (connection, runtime, transport)
}

let sampleRequest = RuntimeModelRequest(requestId: "req-1", modelProfile: "chat.default", messages: [.user("hi")])

func collect(_ stream: AsyncThrowingStream<RuntimeModelEvent, Error>) async -> (events: [RuntimeModelEvent], error: Error?) {
    var events: [RuntimeModelEvent] = []
    do {
        for try await event in stream { events.append(event) }
        return (events, nil)
    } catch {
        return (events, error)
    }
}

func eventually(timeout: Duration = .seconds(2), _ condition: @Sendable () async -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return await condition()
}

// MARK: - Supervisor fakes

final class FakeProcess: RuntimeProcessHandle, @unchecked Sendable {
    let transport: RuntimeTransport
    let memory: InMemoryTransport
    let runtime: ScriptedRuntime
    private let exit = ExitSignal()

    init(script: ScriptedRuntime.Script) {
        memory = InMemoryTransport()
        transport = memory
        runtime = ScriptedRuntime(transport: memory, script: script)
        let runtime = self.runtime
        let memory = self.memory
        let exit = self.exit
        Task {
            await runtime.run()
            await exit.fire(0)  // channel closed (shutdown or crash)
            memory.finish()
        }
    }

    func waitForExit() async -> Int32 { await exit.wait() }

    func terminate() async { crash() }

    func crash() {
        memory.finish()
        Task { await exit.fire(9) }
    }
}

final class FakeLauncher: RuntimeLauncher, @unchecked Sendable {
    private let lock = NSLock()
    private var scripts: [ScriptedRuntime.Script]
    private(set) var launched: [FakeProcess] = []
    var failLaunch = false

    init(scripts: [ScriptedRuntime.Script] = [.init()]) { self.scripts = scripts }

    func launch(_ configuration: RuntimeLaunchConfiguration) throws -> RuntimeProcessHandle {
        try lock.withLock {
            if failLaunch { throw CocoaError(.executableNotLoadable) }
            let script = scripts.count > 1 ? scripts.removeFirst() : (scripts.first ?? .init())
            let process = FakeProcess(script: script)
            launched.append(process)
            return process
        }
    }

    var count: Int { lock.withLock { launched.count } }
    var last: FakeProcess? { lock.withLock { launched.last } }
}

let testConfiguration = RuntimeLaunchConfiguration(
    executableURL: URL(fileURLWithPath: "/usr/bin/true"),
    arguments: [],
    inheritedEnvironment: ["PATH": "/usr/bin"],
    hostVersion: "test",
    helloTimeout: .seconds(2),
    shutdownTimeout: .milliseconds(300),
    restart: RestartPolicy(baseDelay: .milliseconds(1), maxDelay: .milliseconds(5), maxCrashes: 3, window: .seconds(60))
)
