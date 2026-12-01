import Foundation

/// The frame `butler-bridge-host` writes to Chrome when it can't reach Butler for Mac,
/// so the extension can say "Butler for Mac isn't running" instead of a generic offline.
public enum BridgeHostStatus {
    public static let macNotRunningStatus = "mac_not_running"

    public static func macNotRunning(nowMs: Int64, msgId: String = UUID().uuidString) -> BridgeEnvelope {
        BridgeEnvelope(
            msgId: msgId,
            sourceClient: .macos,
            generation: 0,
            sentAtMs: nowMs,
            type: .hostStatus,
            payload: ["status": .string(macNotRunningStatus)]
        )
    }

    /// Native messaging frame: 4-byte little-endian length, then UTF-8 JSON.
    public static func frame(_ envelope: BridgeEnvelope) throws -> Data {
        let body = try JSONEncoder().encode(envelope)
        var length = UInt32(body.count).littleEndian
        var data = Data(bytes: &length, count: 4)
        data.append(body)
        return data
    }
}
