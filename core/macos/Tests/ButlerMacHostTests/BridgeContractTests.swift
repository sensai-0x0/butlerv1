import ButlerCore
@testable import ButlerMacHostKit
import Darwin
import Foundation
import Testing

// MARK: - Fixtures & fakes

/// Shared cross-runtime vectors in `shared/schemas/fixtures/bridge/` (also loaded by the Chrome Vitest suite).
private enum BridgeFixtures {
    static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // ButlerMacHostTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // macos
        .deletingLastPathComponent() // core
        .deletingLastPathComponent() // repo root
    static let fixturesDir = repoRoot.appendingPathComponent("shared/schemas/fixtures/bridge")
    static let schemaURL = repoRoot.appendingPathComponent("shared/schemas/BridgeEnvelope.schema.json")

    static func files(_ kind: String) throws -> [URL] {
        try FileManager.default
            .contentsOfDirectory(at: fixturesDir.appendingPathComponent(kind), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func jsonObject(_ data: Data) throws -> NSDictionary {
        try #require(try JSONSerialization.jsonObject(with: data) as? NSDictionary)
    }

    static func schema() throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: schemaURL)) as? [String: Any])
    }
}

/// In-memory consent store so bridge tests never touch the real Keychain.
private actor FakeConsentStore: ConsentStorePort {
    private var learning: Bool
    private var generation: Int

    init(learning: Bool = false, generation: Int = 0) {
        self.learning = learning
        self.generation = generation
    }

    func currentConsentGeneration() async -> Int { generation }
    func isLearningEnabled() async -> Bool { learning }
    func setLearningEnabled(_ enabled: Bool) async throws -> Int {
        if learning && !enabled { generation += 1 }
        learning = enabled
        return generation
    }
    func incrementConsentGenerationAndPurge() async throws -> Int {
        generation += 1
        learning = false
        return generation
    }
}

private func makeEnvelope(
    _ type: BridgeEnvelope.MessageType,
    protocolVersion: Int = 1,
    generation: Int = 1,
    payload: [String: JSONValue] = [:]
) -> BridgeEnvelope {
    BridgeEnvelope(
        protocolVersion: protocolVersion,
        msgId: "t_\(type.rawValue)",
        sourceClient: .chrome,
        generation: generation,
        sentAtMs: 1_764_633_600_000,
        type: type,
        payload: payload
    )
}

private func contextEvent(origin: String, selection: String? = nil) -> BridgeEnvelope {
    var payload: [String: JSONValue] = [
        "rootKey": .string("chrome"),
        "contextKey": .string("tab"),
        "origin": .string(origin),
        "normalizedPath": .string("/path"),
        "domVersion": .int(1),
    ]
    if let selection { payload["selectionText"] = .string(selection) }
    return makeEnvelope(.contextEvent, generation: 2, payload: payload)
}

/// Pipe pair for exercising the frame codec without a socket.
private struct Pipe {
    let read: Int32
    let write: Int32

    init() throws {
        var fds: [Int32] = [0, 0]
        guard Darwin.pipe(&fds) == 0 else { throw POSIXError(.EMFILE) }
        read = fds[0]
        write = fds[1]
    }

    func send(_ bytes: [UInt8]) {
        _ = bytes.withUnsafeBytes { Darwin.write(write, $0.baseAddress, bytes.count) }
    }

    func closeWrite() { Darwin.close(write) }
    func closeAll() { Darwin.close(read); Darwin.close(write) }
}

private func lengthPrefix(_ length: UInt32) -> [UInt8] {
    withUnsafeBytes(of: length.littleEndian) { Array($0) }
}

private func connectUnixSocket(path: String) -> Int32 {
    let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return -1 }
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8CString)
    withUnsafeMutableBytes(of: &addr.sun_path) { dest in
        bytes.withUnsafeBytes { dest.copyMemory(from: $0) }
    }
    let result = withUnsafePointer(to: &addr) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    guard result == 0 else {
        Darwin.close(fd)
        return -1
    }
    var timeout = timeval(tv_sec: 2, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    return fd
}

// MARK: - Contract (shared fixtures ⇄ Swift Codable)

@Suite("Bridge contract: shared fixtures and schema")
struct BridgeContractFixtureTests {
    @Test("Every valid fixture decodes and re-encodes to identical JSON")
    func validFixturesRoundTrip() throws {
        let files = try BridgeFixtures.files("valid")
        #expect(files.count == 10, "one valid fixture per message type")
        for file in files {
            let data = try Data(contentsOf: file)
            let envelope = try JSONDecoder().decode(BridgeEnvelope.self, from: data)
            let reencoded = try JSONEncoder().encode(envelope)
            #expect(
                try BridgeFixtures.jsonObject(reencoded) == BridgeFixtures.jsonObject(data),
                "\(file.lastPathComponent) changed shape after a Swift round-trip"
            )
        }
    }

    @Test("Valid fixtures cover every MessageType exactly once")
    func validFixturesCoverAllTypes() throws {
        let types = try BridgeFixtures.files("valid").map { file in
            try JSONDecoder().decode(BridgeEnvelope.self, from: Data(contentsOf: file)).type.rawValue
        }
        let schemaTypes = try #require(
            (try BridgeFixtures.schema()["properties"] as? [String: Any])
                .flatMap { $0["type"] as? [String: Any] }
                .flatMap { $0["enum"] as? [String] }
        )
        #expect(types.sorted() == schemaTypes.sorted())
    }

    @Test("Swift enums and encoded keys match BridgeEnvelope.schema.json")
    func swiftModelMatchesSchema() throws {
        let schema = try BridgeFixtures.schema()
        let properties = try #require(schema["properties"] as? [String: Any])
        let required = try #require(schema["required"] as? [String])
        let sourceEnum = try #require((properties["sourceClient"] as? [String: Any])?["enum"] as? [String])

        let swiftSources = [BridgeEnvelope.SourceClient.chrome, .vscode, .macos].map(\.rawValue)
        #expect(swiftSources.sorted() == sourceEnum.sorted())

        var full = makeEnvelope(.hello)
        full.butlerInitiated = true
        let encodedKeys = Set(try BridgeFixtures.jsonObject(JSONEncoder().encode(full)).allKeys.compactMap { $0 as? String })
        #expect(encodedKeys == Set(properties.keys))

        let minimalKeys = Set(try BridgeFixtures.jsonObject(JSONEncoder().encode(makeEnvelope(.hello))).allKeys.compactMap { $0 as? String })
        #expect(minimalKeys == Set(required), "optional butlerInitiated must be omitted when nil")
    }

    /// Codable can't express `const`, `minLength`, `minimum`, or `additionalProperties: false`.
    /// The server drops wrong protocol versions itself. The other three are accepted today;
    /// tightening them is task 2.3 in plans/tasks-bridge.md, so update this list when that lands.
    @Test("Invalid fixtures: Swift rejects structural errors; known gaps are pinned")
    func invalidFixturesPartition() throws {
        let knownAcceptedBySwift: Set<String> = [
            "wrong_protocol_version.json",
            "empty_msg_id.json",
            "negative_generation.json",
            "extra_top_level_field.json",
        ]
        let files = try BridgeFixtures.files("invalid")
        #expect(files.count == 10)
        for file in files {
            let decoded = try? JSONDecoder().decode(BridgeEnvelope.self, from: Data(contentsOf: file))
            if knownAcceptedBySwift.contains(file.lastPathComponent) {
                #expect(decoded != nil, "\(file.lastPathComponent) is now rejected; remove it from the known-gap list")
            } else {
                #expect(decoded == nil, "\(file.lastPathComponent) must not decode")
            }
        }
    }
}

// MARK: - Native Messaging framing

@Suite("Bridge framing: 4-byte LE length prefix, 1 MiB cap")
struct BridgeFramingTests {
    @Test("encode writes a little-endian length equal to the JSON body")
    func encodeLengthPrefix() throws {
        let frame = try NativeMessagingFraming.encode(makeEnvelope(.hello))
        let declared = frame.prefix(4).withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) }
        #expect(Int(declared) == frame.count - 4)
        #expect(try BridgeFixtures.jsonObject(frame.dropFirst(4))["type"] as? String == "hello")
    }

    @Test("writeFrame then readFrame round-trips several frames in order")
    func pipeRoundTrip() throws {
        let pipe = try Pipe()
        defer { pipe.closeAll() }
        let first = makeEnvelope(.hello)
        let second = contextEvent(origin: "https://linear.app")
        try NativeMessagingFraming.writeFrame(first, to: pipe.write)
        try NativeMessagingFraming.writeFrame(second, to: pipe.write)
        #expect(try NativeMessagingFraming.readFrame(from: pipe.read) == first)
        #expect(try NativeMessagingFraming.readFrame(from: pipe.read) == second)
    }

    @Test("readFrame returns nil on clean EOF")
    func cleanEOF() throws {
        let pipe = try Pipe()
        pipe.closeWrite()
        defer { Darwin.close(pipe.read) }
        #expect(try NativeMessagingFraming.readFrame(from: pipe.read) == nil)
    }

    @Test("readFrame rejects zero and oversize lengths", arguments: [UInt32(0), NativeMessagingFraming.maxFrameBytes + 1])
    func rejectsBadLengths(length: UInt32) throws {
        let pipe = try Pipe()
        defer { pipe.closeAll() }
        pipe.send(lengthPrefix(length))
        #expect(throws: NativeMessagingFraming.FramingError.self) {
            _ = try NativeMessagingFraming.readFrame(from: pipe.read)
        }
    }

    @Test("readFrame throws on a truncated header or body")
    func rejectsTruncation() throws {
        let header = try Pipe()
        header.send([0x10, 0x00])
        header.closeWrite()
        defer { Darwin.close(header.read) }
        #expect(throws: NativeMessagingFraming.FramingError.self) {
            _ = try NativeMessagingFraming.readFrame(from: header.read)
        }

        let body = try Pipe()
        body.send(lengthPrefix(50) + Array("{\"protocolVersion\":1".utf8))
        body.closeWrite()
        defer { Darwin.close(body.read) }
        #expect(throws: NativeMessagingFraming.FramingError.self) {
            _ = try NativeMessagingFraming.readFrame(from: body.read)
        }
    }

    @Test("readFrame surfaces JSON that is not a BridgeEnvelope as a decoding error")
    func rejectsNonEnvelopeJSON() throws {
        let pipe = try Pipe()
        defer { pipe.closeAll() }
        let body = Array("{\"protocolVersion\":1,\"status\":\"mac_host_unavailable\"}".utf8)
        pipe.send(lengthPrefix(UInt32(body.count)) + body)
        #expect(throws: DecodingError.self) {
            _ = try NativeMessagingFraming.readFrame(from: pipe.read)
        }
    }

    @Test("The helper's 'Mac app not running' frame is a valid host_status envelope")
    func hostStatusFrameIsAnEnvelope() throws {
        let envelope = BridgeHostStatus.macNotRunning(nowMs: 1_764_633_600_000, msgId: "fixed")
        #expect(envelope.type == .hostStatus)
        #expect(envelope.sourceClient == .macos)
        #expect(envelope.payload["status"] == .string(BridgeHostStatus.macNotRunningStatus))

        let pipe = try Pipe()
        defer { pipe.closeAll() }
        pipe.send(Array(try BridgeHostStatus.frame(envelope)))
        #expect(try NativeMessagingFraming.readFrame(from: pipe.read) == envelope)
    }
}

// MARK: - BridgeServerActor message handling

@Suite("Bridge server: message handling")
struct BridgeServerHandlingTests {
    private func makeServer(learning: Bool = false) -> (BridgeServerActor, Controller, FakeConsentStore) {
        let controller = Controller(clock: SystemClock())
        let consent = FakeConsentStore(learning: learning, generation: 4)
        return (BridgeServerActor(controller: controller, consentStore: consent), controller, consent)
    }

    @Test("hello_ack reports enabled, learning and consentGeneration from the stores")
    func helloAckReflectsConsent() async throws {
        let (server, _, _) = makeServer(learning: true)
        let ack = try #require(await server.handleEnvelope(makeEnvelope(.hello)))
        #expect(ack.type == .helloAck)
        #expect(ack.sourceClient == .macos)
        #expect(ack.payload["enabled"] == .bool(true))
        #expect(ack.payload["learningEnabled"] == .bool(true))
        #expect(ack.payload["consentGeneration"] == .int(4))
    }

    @Test("Frames with an unsupported protocolVersion are dropped without a reply")
    func dropsUnsupportedVersion() async {
        let (server, _, _) = makeServer()
        #expect(await server.handleEnvelope(makeEnvelope(.hello, protocolVersion: 2)) == nil)
    }

    @Test("Replies to Mac-only message types sent by a client are ignored")
    func ignoresServerOnlyTypes() async {
        let (server, _, _) = makeServer()
        for type in [BridgeEnvelope.MessageType.helloAck, .candidateOffer, .candidateClear, .actionResult, .hostStatus] {
            #expect(await server.handleEnvelope(makeEnvelope(type)) == nil, "\(type.rawValue)")
        }
    }

    @Test("context_event on a supported connector origin produces candidate_offer")
    func offerForSupportedOrigin() async throws {
        let (server, _, _) = makeServer()
        let offer = try #require(await server.handleEnvelope(contextEvent(origin: "https://linear.app")))
        #expect(offer.type == .candidateOffer)
        for key in ["candidateId", "targetSummary", "targetKind", "targetRef", "reason", "expiresAtMs", "allowedAction"] {
            #expect(offer.payload[key] != nil, "candidate_offer missing \(key)")
        }
    }

    /// Characterizes gap 4: GitHub/ChatGPT/Claude transitions without a selection never yield an offer.
    @Test("context_event on an unsupported origin with no selection produces candidate_clear")
    func clearForUnsupportedOrigin() async throws {
        let (server, _, _) = makeServer()
        let reply = try #require(await server.handleEnvelope(contextEvent(origin: "https://github.com")))
        #expect(reply.type == .candidateClear)
        #expect(reply.payload["reason"] == .string("no_matching_candidate"))
    }

    @Test("context_event with an explicit selection offers on any origin")
    func offerForSelection() async throws {
        let (server, _, _) = makeServer()
        let reply = try #require(await server.handleEnvelope(contextEvent(origin: "https://github.com", selection: "Notes")))
        #expect(reply.type == .candidateOffer)
    }

    @Test("preview_decision with an unknown choice is ignored")
    func unknownChoiceIgnored() async {
        let (server, _, _) = makeServer()
        _ = await server.handleEnvelope(contextEvent(origin: "https://linear.app"))
        let reply = await server.handleEnvelope(makeEnvelope(.previewDecision, generation: 2, payload: ["choice": .string("approve")]))
        #expect(reply == nil)
    }

    @Test("Dismiss clears the candidate; a later open reports stale-context instead of acting")
    func dismissThenOpen() async throws {
        let (server, _, _) = makeServer()
        _ = await server.handleEnvelope(contextEvent(origin: "https://linear.app"))
        let dismissed = await server.handleEnvelope(makeEnvelope(.previewDecision, generation: 2, payload: ["choice": .string("dismiss")]))
        #expect(dismissed == nil)
        let opened = try #require(await server.handleEnvelope(makeEnvelope(.executeAction, generation: 2)))
        #expect(opened.type == .actionResult)
        #expect(opened.payload["status"] == .string("stale-context"))
        #expect(opened.payload["candidateId"] == .string(""))
    }

    @Test("execute_action opens the active candidate and stamps butlerInitiated")
    func executeActionOpens() async throws {
        let (server, _, _) = makeServer()
        _ = await server.handleEnvelope(contextEvent(origin: "https://linear.app"))
        let result = try #require(await server.handleEnvelope(makeEnvelope(.executeAction, generation: 2)))
        #expect(result.type == .actionResult)
        #expect(result.butlerInitiated == true)
        #expect(result.payload["butlerInitiated"] == .bool(true))
    }

    @Test("consent_update from Chrome pauses Butler and is reflected in the next hello_ack")
    func consentUpdateAppliesAndPersists() async throws {
        let (server, controller, consent) = makeServer(learning: true)
        let reply = await server.handleEnvelope(makeEnvelope(.consentUpdate, payload: [
            "enabled": .bool(false),
            "learningEnabled": .bool(false),
        ]))
        #expect(reply == nil, "consent_update is fire-and-forget today")
        #expect(await controller.enabled == false)
        #expect(await consent.isLearningEnabled() == false)
        #expect(await consent.currentConsentGeneration() == 5, "revoking learning bumps consentGeneration")

        let ack = try #require(await server.handleEnvelope(makeEnvelope(.hello)))
        #expect(ack.payload["enabled"] == .bool(false))
        #expect(ack.payload["learningEnabled"] == .bool(false))
        #expect(ack.payload["consentGeneration"] == .int(5))
    }

    @Test("consent_update with only one field leaves the other untouched")
    func partialConsentUpdate() async {
        let (server, controller, consent) = makeServer(learning: true)
        _ = await server.handleEnvelope(makeEnvelope(.consentUpdate, payload: ["enabled": .bool(false)]))
        #expect(await controller.enabled == false)
        #expect(await consent.isLearningEnabled() == true)
    }
}

// MARK: - Live socket

@Suite("Bridge server: live AF_UNIX socket", .serialized)
struct BridgeServerSocketTests {
    private func startServer() async throws -> (BridgeServerActor, URL, URL) {
        // Short /tmp path: sockaddr_un.sun_path is limited to 104 bytes.
        let dir = URL(fileURLWithPath: "/tmp/btlr-\(UUID().uuidString.prefix(8))")
        let sock = dir.appendingPathComponent("bridge.sock")
        let server = BridgeServerActor(
            socketURL: sock,
            controller: Controller(clock: SystemClock()),
            consentStore: FakeConsentStore()
        )
        try await server.start()
        return (server, sock, dir)
    }

    @Test("Directory is 0700, socket is 0600, and stop() removes the socket")
    func permissionsAndCleanup() async throws {
        let (server, sock, dir) = try await startServer()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fm = FileManager.default
        let dirPerms = (try fm.attributesOfItem(atPath: dir.path)[.posixPermissions] as? NSNumber)?.intValue ?? 0
        let sockPerms = (try fm.attributesOfItem(atPath: sock.path)[.posixPermissions] as? NSNumber)?.intValue ?? 0
        #expect(dirPerms & 0o777 == 0o700)
        #expect(sockPerms & 0o077 == 0)
        #expect(await server.isListening)

        await server.stop()
        #expect(!fm.fileExists(atPath: sock.path))
        #expect(await server.isListening == false)
    }

    @Test("start() is idempotent and replaces a stale socket file")
    func restartReplacesStaleSocket() async throws {
        let dir = URL(fileURLWithPath: "/tmp/btlr-\(UUID().uuidString.prefix(8))")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let sock = dir.appendingPathComponent("bridge.sock")
        FileManager.default.createFile(atPath: sock.path, contents: Data("stale".utf8))

        let server = BridgeServerActor(socketURL: sock, controller: Controller(clock: SystemClock()), consentStore: FakeConsentStore())
        try await server.start()
        try await server.start()
        defer { Task { await server.stop() } }

        let fd = connectUnixSocket(path: sock.path)
        #expect(fd >= 0)
        if fd >= 0 { Darwin.close(fd) }
    }

    @Test("One connection carries several request/reply exchanges in order")
    func multipleFramesOnOneConnection() async throws {
        let (server, sock, dir) = try await startServer()
        defer {
            Task { await server.stop() }
            try? FileManager.default.removeItem(at: dir)
        }
        let fd = connectUnixSocket(path: sock.path)
        try #require(fd >= 0)
        defer { Darwin.close(fd) }

        try NativeMessagingFraming.writeFrame(makeEnvelope(.hello), to: fd)
        #expect(try NativeMessagingFraming.readFrame(from: fd)?.type == .helloAck)

        try NativeMessagingFraming.writeFrame(contextEvent(origin: "https://linear.app"), to: fd)
        #expect(try NativeMessagingFraming.readFrame(from: fd)?.type == .candidateOffer)

        // consent_update gets no reply; the following hello proves the stream stayed in sync.
        try NativeMessagingFraming.writeFrame(makeEnvelope(.consentUpdate, payload: ["enabled": .bool(false)]), to: fd)
        try NativeMessagingFraming.writeFrame(makeEnvelope(.hello), to: fd)
        let ack = try NativeMessagingFraming.readFrame(from: fd)
        #expect(ack?.type == .helloAck)
        #expect(ack?.payload["enabled"] == .bool(false))
    }

    @Test("Two clients are served independently")
    func concurrentClients() async throws {
        let (server, sock, dir) = try await startServer()
        defer {
            Task { await server.stop() }
            try? FileManager.default.removeItem(at: dir)
        }
        let a = connectUnixSocket(path: sock.path)
        let b = connectUnixSocket(path: sock.path)
        try #require(a >= 0 && b >= 0)
        defer { Darwin.close(a); Darwin.close(b) }

        try NativeMessagingFraming.writeFrame(makeEnvelope(.hello), to: a)
        try NativeMessagingFraming.writeFrame(makeEnvelope(.hello), to: b)
        #expect(try NativeMessagingFraming.readFrame(from: b)?.type == .helloAck)
        #expect(try NativeMessagingFraming.readFrame(from: a)?.type == .helloAck)
    }

    /// Characterizes gap 6: one undecodable frame ends the session with nothing logged.
    @Test("A malformed frame closes the connection")
    func malformedFrameClosesConnection() async throws {
        let (server, sock, dir) = try await startServer()
        defer {
            Task { await server.stop() }
            try? FileManager.default.removeItem(at: dir)
        }
        let fd = connectUnixSocket(path: sock.path)
        try #require(fd >= 0)
        defer { Darwin.close(fd) }

        let junk = Array("{\"not\":\"an envelope\"}".utf8)
        let frame = lengthPrefix(UInt32(junk.count)) + junk
        _ = frame.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, frame.count) }
        #expect(try NativeMessagingFraming.readFrame(from: fd) == nil, "server should close the stream")
    }
}
