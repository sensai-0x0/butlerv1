import ButlerCore
import Darwin
import Foundation

/// A bidirectional frame channel to the runtime. `inbound` yields complete frame bodies,
/// finishes on EOF, and throws on an unrecoverable framing error.
public protocol RuntimeTransport: Sendable {
    var inbound: AsyncThrowingStream<Data, Error> { get }
    func send(_ body: Data) async throws
    func close() async
}

public enum RuntimeTransportError: Error, Equatable, Sendable {
    case closed
    case writeFailed
}

/// Transport over a pair of pipe file handles (the child's stdout and stdin).
public final class PipeRuntimeTransport: RuntimeTransport, @unchecked Sendable {
    public let inbound: AsyncThrowingStream<Data, Error>
    private let reader: FileHandle
    private let writer: FileHandle
    private let writeQueue = DispatchQueue(label: "com.metacogna.butler.runtime.write")
    private let lock = NSLock()
    private var closed = false

    public init(reading reader: FileHandle, writing writer: FileHandle) {
        self.reader = reader
        self.writer = writer
        // A write after the runtime exits must fail with EPIPE, never SIGPIPE-kill Butler.app.
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        let (stream, continuation) = AsyncThrowingStream<Data, Error>.makeStream()
        self.inbound = stream
        let decoder = DecoderBox()
        reader.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                continuation.finish()
                return
            }
            do {
                for body in try decoder.append(chunk) { continuation.yield(body) }
            } catch {
                handle.readabilityHandler = nil
                continuation.finish(throwing: error)
            }
        }
    }

    public func send(_ body: Data) async throws {
        let frame = try LengthPrefixedFrame.encode(body: body)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            writeQueue.async { [self] in
                guard !isClosed else { return continuation.resume(throwing: RuntimeTransportError.closed) }
                do {
                    try writer.write(contentsOf: frame)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: RuntimeTransportError.writeFailed)
                }
            }
        }
    }

    public func close() async {
        let shouldClose = lock.withLock { () -> Bool in
            defer { closed = true }
            return !closed
        }
        guard shouldClose else { return }
        reader.readabilityHandler = nil
        writeQueue.sync { try? writer.close() }
    }

    private var isClosed: Bool { lock.withLock { closed } }
}

/// Serialises decoder state for the readability handler's background queue.
private final class DecoderBox: @unchecked Sendable {
    private var decoder = LengthPrefixedFrameDecoder()
    private let lock = NSLock()

    func append(_ chunk: Data) throws -> [Data] {
        try lock.withLock { try decoder.append(chunk) }
    }
}
