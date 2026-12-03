import ButlerCore
import Darwin
import Foundation
import os

/// Lightweight Chrome Native Messaging stdio <-> bridge.sock CLI shim (`butler-bridge-host`).
/// Translates 4-byte LE uint32 length-prefixed JSON frames between stdin/stdout and the
/// `0600` UID-verified Unix domain socket at `~/Library/Application Support/Butler/bridge.sock`.
private enum BridgeHostShim {
    private static let maxFrameBytes: UInt32 = 1_048_576
    /// Shape only (docs/observability.md, O1): directions, byte and frame counts, errno and duration. Never frames.
    private static let log = Logger(subsystem: "com.metacogna.butler", category: "bridge-host")

    private enum Direction: String {
        case chromeToMac = "chrome_to_mac"
        case macToChrome = "mac_to_chrome"
    }

    /// Frames relayed in each direction, updated from both relay queues.
    private final class Counts: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Direction: Int] = [:]
        func increment(_ direction: Direction) { lock.withLock { values[direction, default: 0] += 1 } }
        func value(_ direction: Direction) -> Int { lock.withLock { values[direction, default: 0] } }
    }

    static func run() -> Int32 {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let sockPath = appSupport.appendingPathComponent("Butler/bridge.sock").path

        let started = Date()
        log.debug("bridge_host.start")
        let sockFD = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard sockFD >= 0 else {
            // Internal failure: exit non-zero so Chrome reports an unknown offline reason.
            log.error("bridge_host.socket_failed errno=\(errno, privacy: .public)")
            return 1
        }
        defer { Darwin.close(sockFD) }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(sockPath.utf8CString)
        guard bytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else {
            log.error("bridge_host.socket_path_too_long bytes=\(bytes.count, privacy: .public)")
            return 1
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { dest in
            bytes.withUnsafeBytes { src in
                dest.copyMemory(from: src)
            }
        }

        let connectRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(sockFD, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connectRes == 0 else {
            log.notice("bridge_host.mac_not_running errno=\(errno, privacy: .public)")
            writeMacNotRunning()
            return 0
        }

        let group = DispatchGroup()
        let counts = Counts()

        // Relay stdin -> bridge.sock
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            while let frame = readFrame(from: STDIN_FILENO, direction: .chromeToMac) {
                if !writeAll(frame, to: sockFD) { break }
                counts.increment(.chromeToMac)
            }
            Darwin.shutdown(sockFD, SHUT_WR)
            group.leave()
        }

        // Relay bridge.sock -> stdout
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            while let frame = readFrame(from: sockFD, direction: .macToChrome) {
                if !writeAll(frame, to: STDOUT_FILENO) { break }
                counts.increment(.macToChrome)
            }
            group.leave()
        }

        group.wait()
        let durationMs = Int(Date().timeIntervalSince(started) * 1000)
        log.info("""
            bridge_host.relay_end chrome_to_mac=\(counts.value(.chromeToMac), privacy: .public) \
            mac_to_chrome=\(counts.value(.macToChrome), privacy: .public) duration_ms=\(durationMs, privacy: .public)
            """)
        return 0
    }

    /// Tells Chrome the Mac app isn't running, as a schema-valid `host_status` envelope.
    private static func writeMacNotRunning() {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        guard let frame = try? BridgeHostStatus.frame(BridgeHostStatus.macNotRunning(nowMs: nowMs)) else { return }
        _ = writeAll(frame, to: STDOUT_FILENO)
    }

    private static func readFrame(from fd: Int32, direction: Direction) -> Data? {
        var header = [UInt8](repeating: 0, count: 4)
        guard readExact(fd: fd, into: &header, count: 4) == 4 else { return nil }
        let length = header.withUnsafeBytes { UInt32(littleEndian: $0.load(as: UInt32.self)) }
        guard length > 0 && length <= maxFrameBytes else {
            log.warning("""
                bridge_host.frame_rejected direction=\(direction.rawValue, privacy: .public) \
                bytes=\(length, privacy: .public)
                """)
            return nil
        }

        var body = [UInt8](repeating: 0, count: Int(length))
        guard readExact(fd: fd, into: &body, count: Int(length)) == Int(length) else { return nil }

        var frame = Data(header)
        frame.append(contentsOf: body)
        return frame
    }

    private static func readExact(fd: Int32, into buf: inout [UInt8], count: Int) -> Int {
        var total = 0
        while total < count {
            let n = buf.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return Darwin.read(fd, base.advanced(by: total), count - total)
            }
            if n == 0 { return total }
            if n < 0 {
                if errno == EINTR { continue }
                return -1
            }
            total += n
        }
        return total
    }

    private static func writeAll(_ data: Data, to fd: Int32) -> Bool {
        data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return false }
            var writtenTotal = 0
            while writtenTotal < data.count {
                let n = Darwin.write(fd, base.advanced(by: writtenTotal), data.count - writtenTotal)
                if n <= 0 { return false }
                writtenTotal += n
            }
            return true
        }
    }

}

exit(BridgeHostShim.run())
