import ButlerCore
import Darwin
import Foundation
import os

private let bridgeLogger = Logger(subsystem: "com.metacogna.butler", category: "bridge")

/// Events surfaced from `BridgeServerActor` to the macOS UI layer.
public enum BridgeUIEvent: Sendable {
    case contextCaptured(noteText: String, sourceRef: String, originURL: String?, candidate: Candidate)
    case candidateCleared(generation: Int)
    case consentChanged(enabled: Bool, learningEnabled: Bool)
    case actionExecuted(OpenResult)
}

/// Native Messaging frame codec (4-byte little-endian uint32 length prefix + UTF-8 JSON).
public enum NativeMessagingFraming {
    public enum FramingError: Error, Sendable {
        case invalidLength(UInt32)
        case truncatedPayload
    }

    public static let maxFrameBytes: UInt32 = 1_048_576

    public static func encode(_ envelope: BridgeEnvelope) throws -> Data {
        let payload = try JSONEncoder().encode(envelope)
        var length = UInt32(payload.count).littleEndian
        var frame = Data(bytes: &length, count: 4)
        frame.append(payload)
        return frame
    }

    public static func readFrame(from fd: Int32) throws -> BridgeEnvelope? {
        guard let body = try readFrameBody(from: fd) else { return nil }
        return try JSONDecoder().decode(BridgeEnvelope.self, from: body)
    }

    /// Reads one length-prefixed frame body without decoding it. Nil on clean EOF;
    /// throws `FramingError` for a bad length or truncation.
    public static func readFrameBody(from fd: Int32) throws -> Data? {
        var lengthBytes = [UInt8](repeating: 0, count: 4)
        let headerRead = Self.readExact(fd: fd, buffer: &lengthBytes, count: 4)
        if headerRead == 0 {
            return nil
        }
        guard headerRead == 4 else {
            throw FramingError.truncatedPayload
        }

        let length = lengthBytes.withUnsafeBytes { ptr -> UInt32 in
            UInt32(littleEndian: ptr.load(as: UInt32.self))
        }
        guard length > 0 && length <= maxFrameBytes else {
            throw FramingError.invalidLength(length)
        }

        var payload = [UInt8](repeating: 0, count: Int(length))
        let bodyRead = Self.readExact(fd: fd, buffer: &payload, count: Int(length))
        guard bodyRead == Int(length) else {
            throw FramingError.truncatedPayload
        }
        return Data(payload)
    }

    public static func writeFrame(_ envelope: BridgeEnvelope, to fd: Int32) throws {
        let frame = try encode(envelope)
        try frame.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var totalWritten = 0
            while totalWritten < frame.count {
                let written = Darwin.write(fd, base.advanced(by: totalWritten), frame.count - totalWritten)
                if written <= 0 {
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                }
                totalWritten += written
            }
        }
    }

    private static func readExact(fd: Int32, buffer: inout [UInt8], count: Int) -> Int {
        var total = 0
        while total < count {
            let n = buffer.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return Darwin.read(fd, base.advanced(by: total), count - total)
            }
            if n == 0 {
                return total
            }
            if n < 0 {
                if errno == EINTR { continue }
                return -1
            }
            total += n
        }
        return total
    }
}

/// Manages the `0600` UID-verified POSIX `AF_UNIX` socket (`bridge.sock`)
/// and installs Chrome's Native Messaging host manifest on demand.
public actor BridgeServerActor {
    private let socketURL: URL
    private let controller: Controller
    private let consentStore: ConsentStorePort
    private let actionRunner: ActionRunnerPort?
    private let clock: ClockPort
    private var uiEventHandler: (@Sendable (BridgeUIEvent) async -> Void)?
    private var listenFD: Int32 = -1
    private let acceptQueue = DispatchQueue(label: "com.metacogna.butler.bridge.accept", qos: .userInitiated)
    private var connections: [UUID: BridgeConnection] = [:]
    private let expirySleeper: @Sendable (Int64) async -> Void

    public init(
        socketURL: URL? = nil,
        controller: Controller,
        consentStore: ConsentStorePort,
        actionRunner: ActionRunnerPort? = nil,
        clock: ClockPort = SystemClock(),
        expirySleeper: @escaping @Sendable (Int64) async -> Void = { ms in
            try? await Task.sleep(nanoseconds: UInt64(max(ms, 0)) * 1_000_000)
        }
    ) {
        if let socketURL {
            self.socketURL = socketURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.socketURL = appSupport.appendingPathComponent("Butler/bridge.sock")
        }
        self.controller = controller
        self.consentStore = consentStore
        self.actionRunner = actionRunner
        self.clock = clock
        self.expirySleeper = expirySleeper
    }

    public func setUIEventHandler(_ handler: @escaping @Sendable (BridgeUIEvent) async -> Void) {
        self.uiEventHandler = handler
    }

    public var isListening: Bool {
        listenFD >= 0
    }

    public var socketPath: String {
        socketURL.path
    }

    /// Clients currently connected (each Chrome profile's helper is one connection).
    public var connectionCount: Int {
        connections.count
    }

    public func start() throws {
        guard listenFD == -1 else { return }
        let dir = socketURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        unlink(socketURL.path)

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketURL.path.utf8CString)
        guard pathBytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else {
            Darwin.close(fd)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(ENAMETOOLONG))
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { dest in
            pathBytes.withUnsafeBytes { src in
                dest.copyMemory(from: src)
            }
        }

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let bindRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, addrLen)
            }
        }
        guard bindRes == 0 else {
            let err = errno
            Darwin.close(fd)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
        }

        chmod(socketURL.path, 0o600)
        guard Darwin.listen(fd, 8) == 0 else {
            let err = errno
            Darwin.close(fd)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
        }

        self.listenFD = fd
        bridgeLogger.info("Butler bridge listening on AF_UNIX socket")

        let server = self
        acceptQueue.async {
            Self.runAcceptLoop(serverFD: fd, server: server)
        }
    }

    public func stop() {
        if listenFD >= 0 {
            Darwin.shutdown(listenFD, SHUT_RDWR)
            Darwin.close(listenFD)
            listenFD = -1
        }
        connections.values.forEach { $0.close() }
        unlink(socketURL.path)
    }

    private nonisolated static func runAcceptLoop(serverFD: Int32, server: BridgeServerActor) {
        while true {
            let clientFD = Darwin.accept(serverFD, nil, nil)
            if clientFD < 0 {
                if errno == EINTR { continue }
                break
            }

            // Enforce same-UID peer authentication via getpeereid()
            var peerUID: uid_t = 0
            var peerGID: gid_t = 0
            guard getpeereid(clientFD, &peerUID, &peerGID) == 0, peerUID == getuid() else {
                bridgeLogger.error("Rejected bridge peer due to UID mismatch")
                Darwin.close(clientFD)
                continue
            }

            let connection = BridgeConnection(fd: clientFD)
            Task { await server.serve(connection) }
        }
    }

    /// Owns one connection for its lifetime: registers it, answers each frame in order,
    /// and forgets it when the client goes away.
    private func serve(_ connection: BridgeConnection) async {
        connections[connection.id] = connection
        for await envelope in connection.frames() {
            await receive(envelope, from: connection)
        }
        connections[connection.id] = nil
        connection.close()
    }

    private func receive(_ envelope: BridgeEnvelope, from connection: BridgeConnection) async {
        if envelope.type == .hello {
            connection.sourceClient = envelope.sourceClient
        }
        let reply = await handleEnvelope(envelope)
        if let reply {
            connection.send(reply)
        }
        await relayToOthers(after: envelope, reply: reply, from: connection)
    }

    /// Keeps every other client in step with a change one client caused.
    private func relayToOthers(after envelope: BridgeEnvelope, reply: BridgeEnvelope?, from connection: BridgeConnection) async {
        switch envelope.type {
        case .consentUpdate:
            broadcast(await consentEnvelope(), excluding: connection.id)
        case .previewDecision where envelope.payload["choice"]?.stringValue == PreviewChoice.dismiss.rawValue:
            broadcast(await candidateClearEnvelope(reason: "dismissed"), excluding: connection.id)
        case .contextEvent where reply?.type == .candidateClear:
            if let reply { broadcast(reply, excluding: connection.id) }
        default:
            break
        }
    }

    /// Sends a frame to every connected client, optionally only one client type.
    /// Clients that haven't said hello yet only receive unfiltered broadcasts.
    public func broadcast(
        _ envelope: BridgeEnvelope,
        to client: BridgeEnvelope.SourceClient? = nil,
        excluding excludedID: UUID? = nil
    ) {
        for connection in connections.values where connection.id != excludedID {
            if let client, connection.sourceClient != client { continue }
            connection.send(envelope)
        }
    }

    /// Pushes the Mac's current consent to every client. Call after any pause, resume,
    /// learning change, or history purge so no client keeps learning on stale consent.
    public func broadcastConsent() async {
        broadcast(await consentEnvelope())
    }

    /// Clears the active candidate everywhere once its TTL has passed.
    public func sweepExpiredCandidate() async {
        guard await controller.expireIfNeeded() else { return }
        let clear = await candidateClearEnvelope(reason: "expired")
        broadcast(clear)
        await uiEventHandler?(.candidateCleared(generation: clear.generation))
    }

    private func scheduleExpirySweep(for candidate: Candidate) {
        let delay = candidate.expiresAtMs - clock.nowMs()
        let sleeper = expirySleeper
        Task { [weak self] in
            await sleeper(delay)
            await self?.sweepExpiredCandidate()
        }
    }

    private func consentEnvelope() async -> BridgeEnvelope {
        BridgeEnvelope(
            msgId: UUID().uuidString,
            sourceClient: .macos,
            generation: await controller.generation,
            sentAtMs: clock.nowMs(),
            type: .consentUpdate,
            payload: [
                "enabled": .bool(await controller.enabled),
                "learningEnabled": .bool(await consentStore.isLearningEnabled()),
                "consentGeneration": .int(await consentStore.currentConsentGeneration()),
            ]
        )
    }

    private func candidateClearEnvelope(reason: String) async -> BridgeEnvelope {
        BridgeEnvelope(
            msgId: UUID().uuidString,
            sourceClient: .macos,
            generation: await controller.generation,
            sentAtMs: clock.nowMs(),
            type: .candidateClear,
            payload: ["reason": .string(reason)]
        )
    }

    public func handleEnvelope(_ envelope: BridgeEnvelope) async -> BridgeEnvelope? {
        guard envelope.protocolVersion == 1 else { return nil }
        let gen = await controller.generation
        let enabled = await controller.enabled
        let learning = await consentStore.isLearningEnabled()
        let consentGen = await consentStore.currentConsentGeneration()

        switch envelope.type {
        case .hello:
            return BridgeEnvelope(
                msgId: UUID().uuidString,
                sourceClient: .macos,
                generation: gen,
                sentAtMs: clock.nowMs(),
                type: .helloAck,
                payload: [
                    "enabled": .bool(enabled),
                    "learningEnabled": .bool(learning),
                    "consentGeneration": .int(consentGen)
                ]
            )

        case .contextEvent:
            let rootKey = envelope.payload["rootKey"]?.stringValue ?? "chrome"
            let contextKey = envelope.payload["contextKey"]?.stringValue ?? "tab"
            let origin = envelope.payload["origin"]?.stringValue
            let normalizedPath = envelope.payload["normalizedPath"]?.stringValue
            let domVersion = envelope.payload["domVersion"]?.intValue ?? 1
            let capturedText = envelope.payload["selectionText"]?.stringValue
                ?? envelope.payload["noteText"]?.stringValue
                ?? ""
            let sourceRef = envelope.payload["url"]?.stringValue
                ?? (origin.flatMap { orig in normalizedPath.map { "\(orig)\($0)" } })
                ?? "chrome://\(contextKey)"

            let snapshot = SourceSnapshot(
                rootKey: rootKey,
                contextKey: contextKey,
                origin: origin,
                normalizedPath: normalizedPath,
                domVersion: domVersion,
                isFocused: envelope.payload["isFocused"]?.boolValue ?? true,
                version: domVersion,
                generation: envelope.generation,
                capturedAtMs: clock.nowMs()
            )

            let candidate = await controller.handleContextTransition(
                snapshot: snapshot,
                butlerInitiated: envelope.butlerInitiated ?? false
            ) { snap, expiresAtMs in
                let trimmed = capturedText.trimmingCharacters(in: .whitespacesAndNewlines)
                let isSupportedHost = (origin?.contains("notion.so") == true)
                    || (origin?.contains("linear.app") == true)
                    || (origin?.contains("docs.google.com") == true)
                guard !trimmed.isEmpty || isSupportedHost else {
                    return nil
                }
                let reason = !trimmed.isEmpty
                    ? "Explicit Chrome selection ready for 'Meeting note to project update'"
                    : "Supported connector page detected (\(origin ?? "web"))"
                return Candidate(
                    id: "cand_\(UUID().uuidString.prefix(8))",
                    source: snap,
                    targetRef: sourceRef,
                    targetSummary: "Open in Workflow Mirror · Meeting note -> Project update",
                    targetKind: .workflow,
                    evidence: CandidateEvidence(kind: "chrome_context", reason: reason),
                    expiresAtMs: expiresAtMs,
                    action: .openWorkflowConsole
                )
            }

            guard let candidate else {
                let updatedGen = await controller.generation
                await uiEventHandler?(.candidateCleared(generation: updatedGen))
                return BridgeEnvelope(
                    msgId: UUID().uuidString,
                    sourceClient: .macos,
                    generation: updatedGen,
                    sentAtMs: clock.nowMs(),
                    type: .candidateClear,
                    payload: ["reason": .string("no_matching_candidate")]
                )
            }

            scheduleExpirySweep(for: candidate)
            await uiEventHandler?(.contextCaptured(
                noteText: capturedText,
                sourceRef: sourceRef,
                originURL: origin,
                candidate: candidate
            ))

            return BridgeEnvelope(
                msgId: UUID().uuidString,
                sourceClient: .macos,
                generation: await controller.generation,
                sentAtMs: clock.nowMs(),
                type: .candidateOffer,
                payload: [
                    "candidateId": .string(candidate.id),
                    "targetSummary": .string(candidate.targetSummary),
                    "targetKind": .string(candidate.targetKind.rawValue),
                    "targetRef": .string(candidate.targetRef),
                    "reason": .string(candidate.evidence.reason),
                    "expiresAtMs": .int(Int(candidate.expiresAtMs)),
                    "allowedAction": .string(candidate.action.rawValue)
                ]
            )

        case .previewDecision, .executeAction:
            let choice: PreviewChoice
            if envelope.type == .executeAction {
                choice = .open
            } else {
                guard let rawChoice = envelope.payload["choice"]?.stringValue,
                      let parsed = PreviewChoice(rawValue: rawChoice) else {
                    return nil
                }
                choice = parsed
            }

            let result = await controller.handlePreviewChoice(choice, actionRunner: actionRunner)
            guard let result else {
                if choice == .dismiss {
                    let updatedGen = await controller.generation
                    await uiEventHandler?(.candidateCleared(generation: updatedGen))
                }
                return nil
            }
            await uiEventHandler?(.actionExecuted(result))
            return BridgeEnvelope(
                msgId: UUID().uuidString,
                sourceClient: .macos,
                generation: result.generation,
                sentAtMs: clock.nowMs(),
                type: .actionResult,
                butlerInitiated: true,
                payload: [
                    "candidateId": .string(result.candidateId),
                    "status": .string(result.status.rawValue),
                    "butlerInitiated": .bool(result.butlerInitiated ?? true)
                ]
            )

        case .consentUpdate:
            let newEnabled = envelope.payload["enabled"]?.boolValue ?? enabled
            let newLearning = envelope.payload["learningEnabled"]?.boolValue ?? learning
            if let enabledFlag = envelope.payload["enabled"]?.boolValue {
                await controller.setEnabled(enabledFlag)
            }
            if let learnFlag = envelope.payload["learningEnabled"]?.boolValue {
                _ = try? await consentStore.setLearningEnabled(learnFlag)
            }
            await uiEventHandler?(.consentChanged(enabled: newEnabled, learningEnabled: newLearning))
            return nil

        default:
            return nil
        }
    }
}
