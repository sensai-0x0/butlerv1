import ButlerCore
@testable import ButlerMacHostKit
import Darwin
import Foundation

// Shared helpers for the bridge test suites. Nothing here touches the real Keychain,
// the real ~/Library, or the network.

/// In-memory consent store so bridge tests never touch the real Keychain.
actor FakeConsentStore: ConsentStorePort {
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

func makeEnvelope(
    _ type: BridgeEnvelope.MessageType,
    protocolVersion: Int = 1,
    generation: Int = 1,
    msgId: String? = nil,
    payload: [String: JSONValue]? = nil
) -> BridgeEnvelope {
    let typed: BridgePayload
    if let payload {
        typed = (try? BridgePayload.decode(type: type, from: payload)) ?? defaultTypedPayload(for: type)
    } else {
        typed = defaultTypedPayload(for: type)
    }
    return BridgeEnvelope(
        protocolVersion: protocolVersion,
        msgId: msgId ?? "t_\(type.rawValue)",
        sourceClient: .chrome,
        generation: generation,
        sentAtMs: 1_764_633_600_000,
        typedPayload: typed
    )
}

private func defaultTypedPayload(for type: BridgeEnvelope.MessageType) -> BridgePayload {
    switch type {
    case .hello:
        return .hello(HelloPayload(client: .chromeExtension))
    case .helloAck:
        return .helloAck(HelloAckPayload(enabled: true, learningEnabled: false, consentGeneration: 0))
    case .contextEvent:
        return .contextEvent(ContextEventPayload(rootKey: "chrome", contextKey: "tab", domVersion: 1, isFocused: true))
    case .candidateOffer:
        return .candidateOffer(
            CandidateOfferPayload(
                candidateId: "cand_1",
                targetSummary: "Open in Workflow Mirror",
                targetKind: .workflow,
                targetRef: "https://linear.app/team/issue",
                reason: "Supported connector page",
                expiresAtMs: 1_764_633_720_000,
                allowedAction: .openWorkflowConsole
            )
        )
    case .candidateClear:
        return .candidateClear(CandidateClearPayload(reason: "test"))
    case .previewDecision:
        return .previewDecision(PreviewDecisionPayload(choice: .dismiss))
    case .executeAction:
        return .executeAction(ExecuteActionPayload(candidateId: "cand_1"))
    case .actionResult:
        return .actionResult(ActionResultPayload(candidateId: "cand_1", status: .opened, butlerInitiated: true))
    case .consentUpdate:
        return .consentUpdate(ConsentUpdatePayload(enabled: true))
    case .hostStatus:
        return .hostStatus(HostStatusPayload(status: .macNotRunning))
    case .workflowDraft:
        return .workflowDraft(
            WorkflowDraft(
                draftId: "draft_1",
                name: "Triage issue",
                createdAtMs: 1_764_633_600_000,
                steps: [BrowserStep(stepId: "step_1", at: 1_764_633_600_000, kind: .visit, site: "Linear", path: "/team/issue")]
            )
        )
    case .workflowDraftAck:
        return .workflowDraftAck(.accepted("draft_1"))
    case .activitySync:
        return .activitySync(ActivitySyncPayload(revision: 1, enabled: true, mode: .listening, recordingSteps: 0, runs: []))
    case .activeReflectionOpen:
        return .activeReflectionOpen(ActiveReflectionOpenPayload(draftId: "draft_1"))
    case .activeReflectionAck:
        return .activeReflectionAck(ActiveReflectionAckPayload(status: .opened, draftId: "draft_1"))
    case .workflowSaved:
        return .workflowSaved(WorkflowSavedPayload(workflowId: "wf_1", name: "Precise workflow", version: 1))
    }
}

func contextEvent(origin: String, selection: String? = nil, msgId: String = "t_context_event") -> BridgeEnvelope {
    BridgeEnvelope(
        msgId: msgId,
        sourceClient: .chrome,
        generation: 2,
        sentAtMs: 1_764_633_600_000,
        typedPayload: .contextEvent(
            ContextEventPayload(
                rootKey: "chrome",
                contextKey: "tab",
                origin: origin,
                normalizedPath: "/path",
                domVersion: 1,
                isFocused: true,
                selectionText: selection
            )
        )
    )
}

/// Pipe pair for exercising the frame codec without a socket.
struct Pipe {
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

func lengthPrefix(_ length: UInt32) -> [UInt8] {
    withUnsafeBytes(of: length.littleEndian) { Array($0) }
}

func connectUnixSocket(path: String) -> Int32 {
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

/// Settable clock shared by a Controller and BridgeServerActor under test.
final class TestClock: ClockPort, @unchecked Sendable {
    private let lock = NSLock()
    private var currentMs: Int64

    init(startMs: Int64 = 1_764_633_600_000) { currentMs = startMs }

    func advance(byMs delta: Int64) {
        lock.lock(); defer { lock.unlock() }
        currentMs += delta
    }

    func nowMs() -> Int64 {
        lock.lock(); defer { lock.unlock() }
        return currentMs
    }

    func iso8601Now() -> String { "2026-12-02T00:00:00Z" }
}

/// Short-path temp dir for a socket (sockaddr_un.sun_path is limited to 104 bytes).
func makeSocketDirectory() -> URL {
    URL(fileURLWithPath: "/tmp/btlr-\(UUID().uuidString.prefix(8))")
}

/// Sets a receive timeout so a missing frame fails fast instead of hanging the suite.
func setReadTimeout(_ fd: Int32, ms: Int) {
    var timeout = timeval(tv_sec: ms / 1000, tv_usec: Int32((ms % 1000) * 1000))
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
}

/// Polls an async condition until it holds or the timeout passes.
func eventually(timeoutMs: Int = 2_000, _ condition: () async -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(Double(timeoutMs) / 1000)
    while Date() < deadline {
        if await condition() { return true }
        try? await Task.sleep(nanoseconds: 10_000_000)
    }
    return await condition()
}

/// Reads frames until one of the wanted type arrives (skipping others), or nil on timeout/EOF.
func readFrame(ofType type: BridgeEnvelope.MessageType, from fd: Int32, maxFrames: Int = 5) -> BridgeEnvelope? {
    for _ in 0..<maxFrames {
        guard let frame = try? NativeMessagingFraming.readFrame(from: fd) else { return nil }
        if frame.type == type { return frame }
    }
    return nil
}
