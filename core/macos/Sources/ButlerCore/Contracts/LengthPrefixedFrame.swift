import Foundation

/// Shared length-prefixed frame codec: 4-byte little-endian `uint32` length, then the body.
/// Used by `butler-bridge` (Native Messaging) and the intelligence runtime channel (ADR-0014).
/// Bodies must be 1...`maxBodyBytes` bytes; anything else cannot be resynchronised.
public enum LengthPrefixedFrame {
    public static let maxBodyBytes = 1_048_576
    public static let headerBytes = 4

    public enum FrameError: Error, Equatable, Sendable {
        case invalidLength(UInt32)
    }

    public static func encode(body: Data) throws -> Data {
        guard !body.isEmpty, body.count <= maxBodyBytes else {
            throw FrameError.invalidLength(UInt32(clamping: body.count))
        }
        var length = UInt32(body.count).littleEndian
        var frame = Data(bytes: &length, count: headerBytes)
        frame.append(body)
        return frame
    }

    public static func encode<T: Encodable>(_ value: T, encoder: JSONEncoder = JSONEncoder()) throws -> Data {
        try encode(body: encoder.encode(value))
    }

    static func readLength(_ header: Data) -> UInt32 {
        header.withUnsafeBytes { raw in
            var value: UInt32 = 0
            withUnsafeMutableBytes(of: &value) { $0.copyMemory(from: UnsafeRawBufferPointer(rebasing: raw.prefix(headerBytes))) }
            return UInt32(littleEndian: value)
        }
    }
}

/// Incremental decoder: feed arbitrary chunks, receive complete frame bodies.
/// Value type, so each reader owns its buffer.
public struct LengthPrefixedFrameDecoder: Sendable {
    private var buffer = Data()

    public init() {}

    /// Bytes buffered but not yet forming a complete frame.
    public var pendingByteCount: Int { buffer.count }

    public mutating func append(_ chunk: Data) throws -> [Data] {
        buffer.append(chunk)
        var bodies: [Data] = []
        while buffer.count >= LengthPrefixedFrame.headerBytes {
            let length = LengthPrefixedFrame.readLength(buffer.prefix(LengthPrefixedFrame.headerBytes))
            guard length > 0, length <= UInt32(LengthPrefixedFrame.maxBodyBytes) else {
                buffer.removeAll()
                throw LengthPrefixedFrame.FrameError.invalidLength(length)
            }
            let total = LengthPrefixedFrame.headerBytes + Int(length)
            guard buffer.count >= total else { break }
            bodies.append(Data(buffer.subdata(in: buffer.startIndex + LengthPrefixedFrame.headerBytes ..< buffer.startIndex + total)))
            buffer = Data(buffer.dropFirst(total))
        }
        return bodies
    }
}
