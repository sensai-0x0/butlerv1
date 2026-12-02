import ButlerCore
import Darwin
import Foundation
import os

private let connectionLogger = Logger(subsystem: "com.metacogna.butler", category: "bridge")

/// One accepted client socket. Reads on its own thread and hands frames to Swift
/// concurrency through an `AsyncStream`; writes go through one serial queue so replies and
/// broadcasts never interleave. Logs categories only, never payloads.
final class BridgeConnection: @unchecked Sendable {
    let id = UUID()
    private let fd: Int32
    private let writeQueue: DispatchQueue
    private let lock = NSLock()
    private var client: BridgeEnvelope.SourceClient?
    private var isClosed = false
    private var isReleased = false

    init(fd: Int32) {
        self.fd = fd
        self.writeQueue = DispatchQueue(label: "com.metacogna.butler.bridge.write.\(id.uuidString.prefix(8))")
        // A vanished peer must produce EPIPE on write, not a SIGPIPE that kills Butler.
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    /// Learned from the client's `hello`; nil until then.
    var sourceClient: BridgeEnvelope.SourceClient? {
        get { lock.withLock { client } }
        set { lock.withLock { client = newValue } }
    }

    /// Queues a frame. A failed write closes the connection; it never blocks the caller.
    func send(_ envelope: BridgeEnvelope) {
        writeQueue.async { [self] in
            guard !lock.withLock({ isClosed }) else { return }
            do {
                try NativeMessagingFraming.writeFrame(envelope, to: fd)
            } catch {
                connectionLogger.info("bridge.write_failed")
                close()
            }
        }
    }

    /// Ends the session: the reader sees EOF, finishes its stream, then releases the fd.
    func close() {
        // Under the lock so it can't race `finish()` and hit a reused fd number.
        lock.withLock {
            guard !isClosed, !isReleased else { return }
            isClosed = true
            Darwin.shutdown(fd, SHUT_RDWR)
        }
    }

    enum InboundFrame: Sendable {
        case envelope(BridgeEnvelope)
        case unsupportedVersion(msgId: String?)
    }

    /// Decoded frames in arrival order. A frame whose JSON doesn't decode is logged and
    /// skipped; an unsupported `protocolVersion` emits `.unsupportedVersion` for version negotiation;
    /// a framing error (bad length, truncation) or EOF ends the stream.
    func frames() -> AsyncStream<InboundFrame> {
        AsyncStream(bufferingPolicy: .unbounded) { continuation in
            // The reader only ends the stream. The owner calls `finish()` after it has answered
            // every frame, so a client that half-closes (as butler-bridge-host does when
            // Chrome's stdin ends) still receives its replies.
            let thread = Thread { [self] in
                readLoop(into: continuation)
                continuation.finish()
            }
            thread.name = "butler.bridge.reader"
            thread.start()
        }
    }

    private struct VersionProbe: Decodable {
        let protocolVersion: Int
        let msgId: String?
    }

    private func readLoop(into continuation: AsyncStream<InboundFrame>.Continuation) {
        while true {
            let body: Data
            do {
                guard let frame = try NativeMessagingFraming.readFrameBody(from: fd) else { return }
                body = frame
            } catch {
                connectionLogger.info("bridge.framing_error")
                return
            }
            do {
                continuation.yield(.envelope(try JSONDecoder().decode(BridgeEnvelope.self, from: body)))
            } catch {
                if let probe = try? JSONDecoder().decode(VersionProbe.self, from: body),
                   probe.protocolVersion != 1 {
                    connectionLogger.info("bridge.unsupported_protocol_version")
                    let validMsgId = probe.msgId.flatMap { $0.isEmpty ? nil : $0 }
                    continuation.yield(.unsupportedVersion(msgId: validMsgId))
                } else {
                    connectionLogger.info("bridge.frame_rejected")
                }
            }
        }
    }

    /// Flushes queued replies, then releases the socket. Call once, after `frames()` ends.
    func finish() {
        // Pending writes run first (unless the connection was already closed), so replies to
        // the last frames still go out; only then can the fd number be reused.
        writeQueue.sync {}
        lock.withLock {
            guard !isReleased else { return }
            isReleased = true
            isClosed = true
            Darwin.close(fd)
        }
    }
}
