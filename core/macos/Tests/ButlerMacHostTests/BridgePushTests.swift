import ButlerCore
@testable import ButlerMacHostKit
import Darwin
import Foundation
import Testing

/// A running server plus helpers for connecting clients to it.
private struct LiveBridge {
    let server: BridgeServerActor
    let controller: Controller
    let consent: FakeConsentStore
    let clock: TestClock
    let socket: URL
    let dir: URL

    static func start(learning: Bool = true) async throws -> LiveBridge {
        let clock = TestClock()
        let controller = Controller(clock: clock)
        let consent = FakeConsentStore(learning: learning, generation: 4)
        let dir = makeSocketDirectory()
        let socket = dir.appendingPathComponent("bridge.sock")
        let server = BridgeServerActor(socketURL: socket, controller: controller, consentStore: consent, clock: clock)
        try await server.start()
        return LiveBridge(server: server, controller: controller, consent: consent, clock: clock, socket: socket, dir: dir)
    }

    /// Connects and completes the hello handshake as the given client type.
    func connect(as client: BridgeEnvelope.SourceClient = .chrome) throws -> Int32 {
        let fd = connectUnixSocket(path: socket.path)
        guard fd >= 0 else { throw POSIXError(.ECONNREFUSED) }
        setReadTimeout(fd, ms: 1_000)
        var hello = makeEnvelope(.hello)
        hello.sourceClient = client
        try NativeMessagingFraming.writeFrame(hello, to: fd)
        guard try NativeMessagingFraming.readFrame(from: fd)?.type == .helloAck else { throw POSIXError(.EPROTO) }
        return fd
    }

    func stop() async {
        await server.stop()
        try? FileManager.default.removeItem(at: dir)
    }
}

/// True if no frame arrives on `fd` within `ms`.
private func staysQuiet(_ fd: Int32, ms: Int = 150) -> Bool {
    setReadTimeout(fd, ms: ms)
    defer { setReadTimeout(fd, ms: 1_000) }
    return (try? NativeMessagingFraming.readFrame(from: fd)) == nil
}

@Suite("Bridge push: connection registry", .serialized)
struct BridgeRegistryTests {
    @Test("Connections are tracked and removed when they close")
    func tracksConnections() async throws {
        let bridge = try await LiveBridge.start()
        let a = try bridge.connect()
        let b = try bridge.connect()
        #expect(await eventually { await bridge.server.connectionCount == 2 })

        Darwin.close(a)
        #expect(await eventually { await bridge.server.connectionCount == 1 })
        Darwin.close(b)
        #expect(await eventually { await bridge.server.connectionCount == 0 })
        await bridge.stop()
    }

    @Test("A client that vanished doesn't stop a broadcast reaching the others")
    func deadClientDoesNotBlockBroadcast() async throws {
        let bridge = try await LiveBridge.start()
        let a = try bridge.connect()
        let b = try bridge.connect()
        defer { Darwin.close(b) }
        #expect(await eventually { await bridge.server.connectionCount == 2 })
        Darwin.close(a)

        await bridge.server.broadcast(makeEnvelope(.candidateClear, payload: ["reason": .string("test")]))
        #expect(readFrame(ofType: .candidateClear, from: b) != nil)
        await bridge.stop()
    }

    @Test("Broadcast can target one client type")
    func broadcastFilter() async throws {
        let bridge = try await LiveBridge.start()
        let chrome = try bridge.connect(as: .chrome)
        let vscode = try bridge.connect(as: .vscode)
        defer { Darwin.close(chrome); Darwin.close(vscode) }
        #expect(await eventually { await bridge.server.connectionCount == 2 })

        await bridge.server.broadcast(makeEnvelope(.candidateClear), to: .vscode)
        #expect(readFrame(ofType: .candidateClear, from: vscode) != nil)
        #expect(staysQuiet(chrome))
        await bridge.stop()
    }

    @Test("stop() closes every client connection")
    func stopClosesClients() async throws {
        let bridge = try await LiveBridge.start()
        let fd = try bridge.connect()
        defer { Darwin.close(fd) }
        #expect(await eventually { await bridge.server.connectionCount == 1 })
        await bridge.stop()
        #expect(try NativeMessagingFraming.readFrame(from: fd) == nil, "client should see EOF")
    }
}

@Suite("Bridge push: consent", .serialized)
struct BridgeConsentPushTests {
    @Test("Pausing on the Mac reaches a connected client within 100 ms, unsolicited")
    func pauseIsPushed() async throws {
        let bridge = try await LiveBridge.start()
        let fd = try bridge.connect()
        defer { Darwin.close(fd) }
        #expect(await eventually { await bridge.server.connectionCount == 1 })

        let started = Date()
        await bridge.controller.setEnabled(false)
        await bridge.server.broadcastConsent()
        let pushed = try #require(readFrame(ofType: .consentUpdate, from: fd))
        #expect(Date().timeIntervalSince(started) < 0.1)
        #expect(pushed.sourceClient == .macos)
        #expect(pushed.payload["enabled"] == .bool(false))
        #expect(pushed.payload["learningEnabled"] == .bool(true))
        #expect(pushed.payload["consentGeneration"] == .int(4))
        await bridge.stop()
    }

    @Test("Revoking learning on the Mac pushes the new consentGeneration")
    func revokeIsPushed() async throws {
        let bridge = try await LiveBridge.start()
        let fd = try bridge.connect()
        defer { Darwin.close(fd) }
        #expect(await eventually { await bridge.server.connectionCount == 1 })

        _ = try await bridge.consent.setLearningEnabled(false)
        await bridge.server.broadcastConsent()
        let pushed = try #require(readFrame(ofType: .consentUpdate, from: fd))
        #expect(pushed.payload["learningEnabled"] == .bool(false))
        #expect(pushed.payload["consentGeneration"] == .int(5))
        await bridge.stop()
    }

    @Test("A consent_update from one client is re-broadcast to the others, not echoed")
    func consentFromClientIsRelayed() async throws {
        let bridge = try await LiveBridge.start()
        let sender = try bridge.connect()
        let other = try bridge.connect()
        defer { Darwin.close(sender); Darwin.close(other) }
        #expect(await eventually { await bridge.server.connectionCount == 2 })

        try NativeMessagingFraming.writeFrame(makeEnvelope(.consentUpdate, payload: ["enabled": .bool(false)]), to: sender)
        let relayed = try #require(readFrame(ofType: .consentUpdate, from: other))
        #expect(relayed.sourceClient == .macos)
        #expect(relayed.payload["enabled"] == .bool(false))
        #expect(staysQuiet(sender))
        await bridge.stop()
    }
}

@Suite("Bridge push: candidate lifecycle", .serialized)
struct BridgeCandidatePushTests {
    @Test("An expired candidate is cleared on every client with the current generation")
    func expiryIsPushed() async throws {
        let bridge = try await LiveBridge.start()
        let a = try bridge.connect()
        let b = try bridge.connect()
        defer { Darwin.close(a); Darwin.close(b) }
        #expect(await eventually { await bridge.server.connectionCount == 2 })

        try NativeMessagingFraming.writeFrame(contextEvent(origin: "https://linear.app"), to: a)
        #expect(readFrame(ofType: .candidateOffer, from: a) != nil)

        await bridge.server.sweepExpiredCandidate()
        #expect(staysQuiet(b), "nothing to clear before the TTL")

        bridge.clock.advance(byMs: 120_001)
        await bridge.server.sweepExpiredCandidate()
        let generation = await bridge.controller.generation
        for fd in [a, b] {
            let clear = try #require(readFrame(ofType: .candidateClear, from: fd))
            #expect(clear.payload["reason"] == .string("expired"))
            #expect(clear.generation == generation)
        }
        await bridge.stop()
    }

    @Test("Dismiss from one client clears the candidate on the others")
    func dismissIsPushed() async throws {
        let bridge = try await LiveBridge.start()
        let a = try bridge.connect()
        let b = try bridge.connect()
        defer { Darwin.close(a); Darwin.close(b) }
        #expect(await eventually { await bridge.server.connectionCount == 2 })

        try NativeMessagingFraming.writeFrame(contextEvent(origin: "https://linear.app"), to: a)
        #expect(readFrame(ofType: .candidateOffer, from: a) != nil)
        try NativeMessagingFraming.writeFrame(
            makeEnvelope(.previewDecision, generation: 2, payload: ["choice": .string("dismiss")]),
            to: a
        )
        let clear = try #require(readFrame(ofType: .candidateClear, from: b))
        #expect(clear.payload["reason"] == .string("dismissed"))
        await bridge.stop()
    }

    @Test("The server schedules its own expiry sweep after an offer")
    func expirySweepIsScheduled() async throws {
        let clock = TestClock()
        let controller = Controller(clock: clock)
        let dir = makeSocketDirectory()
        let sleeper = ExpirySleeperSpy()
        let server = BridgeServerActor(
            socketURL: dir.appendingPathComponent("bridge.sock"),
            controller: controller,
            consentStore: FakeConsentStore(),
            clock: clock,
            expirySleeper: { ms in await sleeper.record(ms) }
        )
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = await server.handleEnvelope(contextEvent(origin: "https://linear.app"))
        #expect(await eventually { await sleeper.requests.first.map { $0 >= 120_000 } ?? false })
    }
}

private actor ExpirySleeperSpy {
    private(set) var requests: [Int64] = []
    func record(_ ms: Int64) { requests.append(ms) }
}

@Suite("Bridge push: robust reads", .serialized)
struct BridgeRobustReadTests {
    @Test("A frame with undecodable JSON is skipped and the connection stays open")
    func malformedJSONIsSkipped() async throws {
        let bridge = try await LiveBridge.start()
        let fd = try bridge.connect()
        defer { Darwin.close(fd) }

        let junk = Array("{\"not\":\"an envelope\"}".utf8)
        let frame = lengthPrefix(UInt32(junk.count)) + junk
        _ = frame.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, frame.count) }
        try NativeMessagingFraming.writeFrame(makeEnvelope(.hello), to: fd)
        #expect(try NativeMessagingFraming.readFrame(from: fd)?.type == .helloAck)
        await bridge.stop()
    }

    @Test("An unsupported protocolVersion wire frame receives hello_ack with supportedVersions and keeps connection open")
    func unsupportedWireVersionGetsSupportedVersions() async throws {
        let bridge = try await LiveBridge.start()
        let fd = try bridge.connect()
        defer { Darwin.close(fd) }

        let v2Hello = Array("{\"protocolVersion\":2,\"msgId\":\"wire_v2\",\"sourceClient\":\"chrome\",\"generation\":0,\"sentAtMs\":1,\"type\":\"hello\",\"payload\":{\"client\":\"chrome-extension\"}}".utf8)
        let frame = lengthPrefix(UInt32(v2Hello.count)) + v2Hello
        _ = frame.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, frame.count) }

        let ack = try #require(try NativeMessagingFraming.readFrame(from: fd))
        #expect(ack.type == .helloAck)
        #expect(ack.inReplyTo == "wire_v2")
        if case let .helloAck(payload) = ack.typedPayload {
            #expect(payload.supportedVersions == [1])
        } else {
            Issue.record("Expected helloAck payload")
        }

        try NativeMessagingFraming.writeFrame(makeEnvelope(.hello), to: fd)
        #expect(try NativeMessagingFraming.readFrame(from: fd)?.type == .helloAck)
        await bridge.stop()
    }

    /// butler-bridge-host half-closes (SHUT_WR) when Chrome's stdin ends; replies must still arrive.
    @Test("A client that half-closes after sending still gets its reply")
    func halfCloseStillGetsReply() async throws {
        let bridge = try await LiveBridge.start()
        let fd = connectUnixSocket(path: bridge.socket.path)
        try #require(fd >= 0)
        defer { Darwin.close(fd) }
        setReadTimeout(fd, ms: 1_000)

        try NativeMessagingFraming.writeFrame(makeEnvelope(.hello), to: fd)
        Darwin.shutdown(fd, SHUT_WR)
        #expect(try NativeMessagingFraming.readFrame(from: fd)?.type == .helloAck)
        #expect(await eventually { await bridge.server.connectionCount == 0 })
        await bridge.stop()
    }

    @Test("A broken length prefix still closes the connection")
    func framingErrorCloses() async throws {
        let bridge = try await LiveBridge.start()
        let fd = try bridge.connect()
        defer { Darwin.close(fd) }
        let zero = lengthPrefix(0)
        _ = zero.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, zero.count) }
        #expect(try NativeMessagingFraming.readFrame(from: fd) == nil)
        #expect(await eventually { await bridge.server.connectionCount == 0 })
        await bridge.stop()
    }
}
