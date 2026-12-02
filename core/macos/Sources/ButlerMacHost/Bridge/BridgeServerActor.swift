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
    /// Latest live activity from Chrome. In memory only.
    case chromeActivity(ChromeActivity)
    /// A workflow recorded in Chrome was stored in the library.
    case workflowSavedFromChrome(Workflow)
    /// Number of connected bridge clients changed (Chrome opened or closed).
    case clientsChanged(Int)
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
        return try JSONDecoder().decode(BridgeEnvelope.self, from: Data(payload))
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
    private let library: StorePort?
    /// Connected bridge clients, so the Mac can push changes without being asked.
    private var clients: Set<Int32> = []
    /// Highest `activity_sync` revision seen in this Chrome session; older ones are stale.
    private var lastActivityRevision = -1
    private var uiEventHandler: (@Sendable (BridgeUIEvent) async -> Void)?
    private var listenFD: Int32 = -1
    private let acceptQueue = DispatchQueue(label: "com.metacogna.butler.bridge.accept", qos: .userInitiated)
    private let clientQueue = DispatchQueue(label: "com.metacogna.butler.bridge.client", qos: .userInitiated, attributes: .concurrent)

    public init(
        socketURL: URL? = nil,
        controller: Controller,
        consentStore: ConsentStorePort,
        actionRunner: ActionRunnerPort? = nil,
        library: StorePort? = nil,
        clock: ClockPort = SystemClock()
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
        self.library = library
        self.clock = clock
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
        let cQueue = clientQueue
        acceptQueue.async {
            Self.runAcceptLoop(serverFD: fd, clientQueue: cQueue, server: server)
        }
    }

    public func stop() {
        if listenFD >= 0 {
            Darwin.shutdown(listenFD, SHUT_RDWR)
            Darwin.close(listenFD)
            listenFD = -1
        }
        unlink(socketURL.path)
    }

    private nonisolated static func runAcceptLoop(
        serverFD: Int32,
        clientQueue: DispatchQueue,
        server: BridgeServerActor
    ) {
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

            clientQueue.async {
                Self.runClientLoop(fd: clientFD, server: server)
            }
        }
    }

    private nonisolated static func runClientLoop(fd: Int32, server: BridgeServerActor) {
        Self.blocking { await server.register(fd) }
        defer {
            Self.blocking { await server.unregister(fd) }
            Darwin.close(fd)
        }
        while let incoming = try? NativeMessagingFraming.readFrame(from: fd) {
            Self.blocking {
                if let reply = await server.handleEnvelope(incoming) {
                    await server.write(reply, to: fd)
                }
            }
        }
    }

    /// Runs async work from the blocking client thread and waits for it.
    private nonisolated static func blocking(_ work: @escaping @Sendable () async -> Void) {
        let sem = DispatchSemaphore(value: 0)
        Task {
            await work()
            sem.signal()
        }
        sem.wait()
    }

    private func register(_ fd: Int32) async {
        clients.insert(fd)
        await uiEventHandler?(.clientsChanged(clients.count))
    }

    private func unregister(_ fd: Int32) async {
        clients.remove(fd)
        await uiEventHandler?(.clientsChanged(clients.count))
    }

    /// All writes go through the actor so a reply and a broadcast never interleave on one fd.
    private func write(_ envelope: BridgeEnvelope, to fd: Int32) {
        do {
            try NativeMessagingFraming.writeFrame(envelope, to: fd)
        } catch {
            bridgeLogger.error("Bridge write failed; dropping client")
            clients.remove(fd)
        }
    }

    public var connectedClientCount: Int { clients.count }

    /// Pushes Mac-owned consent to every connected client. Called when the user changes it here.
    public func broadcastConsent() async {
        let envelope = BridgeEnvelope(
            msgId: UUID().uuidString,
            sourceClient: .macos,
            generation: await controller.generation,
            sentAtMs: clock.nowMs(),
            type: .consentUpdate,
            payload: await consentPayload()
        )
        for fd in clients {
            write(envelope, to: fd)
        }
    }

    private func consentPayload() async -> [String: JSONValue] {
        [
            "enabled": .bool(await controller.enabled),
            "learningEnabled": .bool(await consentStore.isLearningEnabled()),
            "consentGeneration": .int(await consentStore.currentConsentGeneration())
        ]
    }

    public func handleEnvelope(_ envelope: BridgeEnvelope) async -> BridgeEnvelope? {
        guard envelope.protocolVersion == 1 else { return nil }
        let gen = await controller.generation
        let enabled = await controller.enabled
        let learning = await consentStore.isLearningEnabled()
        let consentGen = await consentStore.currentConsentGeneration()

        switch envelope.type {
        case .hello:
            lastActivityRevision = -1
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
            // A malformed consent change is refused outright, never applied in part.
            guard let consent = try? BridgePayloadCodec.decode(ConsentPayload.self, from: envelope.payload).validated() else {
                bridgeLogger.error("Rejected malformed consent_update")
                return nil
            }
            if let enabledFlag = consent.enabled {
                await controller.setEnabled(enabledFlag)
            }
            if let learnFlag = consent.learningEnabled {
                _ = try? await consentStore.setLearningEnabled(learnFlag)
            }
            await uiEventHandler?(.consentChanged(
                enabled: consent.enabled ?? enabled,
                learningEnabled: consent.learningEnabled ?? learning
            ))
            return nil

        case .activitySync:
            guard let activity = try? BridgePayloadCodec.decode(ChromeActivity.self, from: envelope.payload).validated() else {
                bridgeLogger.error("Rejected malformed activity_sync")
                return nil
            }
            guard activity.revision > lastActivityRevision else { return nil }
            lastActivityRevision = activity.revision
            await uiEventHandler?(.chromeActivity(activity))
            return nil

        case .workflowSaved:
            return await handleWorkflowSaved(envelope.payload, generation: gen)

        default:
            return nil
        }
    }

    private func handleWorkflowSaved(_ payload: [String: JSONValue], generation: Int) async -> BridgeEnvelope? {
        let draftId = payload["draftId"]?.stringValue ?? ""
        let status: WorkflowAckPayload.Status
        do {
            let saved = try BridgePayloadCodec.decode(ChromeSavedWorkflow.self, from: payload).validated()
            guard let library else { throw BridgePayloadError.malformed }
            let workflow = saved.asWorkflow()
            try await library.saveWorkflow(workflow)
            await uiEventHandler?(.workflowSavedFromChrome(workflow))
            status = .saved
        } catch {
            bridgeLogger.error("Refused a workflow saved in Chrome")
            status = .rejected
        }
        guard !draftId.isEmpty else { return nil }
        return BridgeEnvelope(
            msgId: UUID().uuidString,
            sourceClient: .macos,
            generation: generation,
            sentAtMs: clock.nowMs(),
            type: .workflowAck,
            payload: WorkflowAckPayload(draftId: draftId, status: status).jsonPayload
        )
    }

    /// Resolves the bundled `butler-bridge-host` binary inside `Butler.app/Contents/Helpers/`
    /// or adjacent build directories during local development.
    public static func resolveBundledHelperPath() -> String? {
        let fm = FileManager.default
        let candidates = [
            Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/butler-bridge-host").path,
            Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("butler-bridge-host").path,
            Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("../Helpers/butler-bridge-host").standardized.path
        ].compactMap { $0 }

        for path in candidates where fm.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    /// Writes the Chrome Native Messaging manifest pinned to explicit extension `allowed_origins`.
    public static func installNativeMessagingManifest(
        helperPath: String,
        allowedOrigins: [String]
    ) throws -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let hostsDir = appSupport
            .appendingPathComponent("Google/Chrome/NativeMessagingHosts", isDirectory: true)
        try FileManager.default.createDirectory(at: hostsDir, withIntermediateDirectories: true)

        let manifestURL = hostsDir.appendingPathComponent("com.metacogna.butler.bridge.json")
        let manifest: [String: Any] = [
            "name": "com.metacogna.butler.bridge",
            "description": "Butler local workflow companion bridge",
            "path": helperPath,
            "type": "stdio",
            "allowed_origins": allowedOrigins
        ]
        let data = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: manifestURL, options: .atomic)
        return manifestURL
    }
}
