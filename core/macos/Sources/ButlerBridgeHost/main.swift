import Darwin
import Foundation

/// Lightweight Chrome Native Messaging stdio <-> bridge.sock CLI shim (`butler-bridge-host`).
/// Translates 4-byte LE uint32 length-prefixed JSON frames between stdin/stdout and the
/// `0600` UID-verified Unix domain socket at `~/Library/Application Support/Butler/bridge.sock`.
private enum BridgeHostShim {
    private static let maxFrameBytes: UInt32 = 1_048_576

    static func run() -> Int32 {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let sockPath = appSupport.appendingPathComponent("Butler/bridge.sock").path

        let sockFD = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard sockFD >= 0 else {
            writeStructuredError("socket_create_failed")
            return 1
        }
        defer { Darwin.close(sockFD) }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(sockPath.utf8CString)
        guard bytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else {
            writeStructuredError("socket_path_too_long")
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
            writeStructuredError("mac_host_unavailable")
            return 0
        }

        let group = DispatchGroup()

        // Relay stdin -> bridge.sock
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            while let frame = readFrame(from: STDIN_FILENO) {
                if !writeAll(frame, to: sockFD) { break }
            }
            Darwin.shutdown(sockFD, SHUT_WR)
            group.leave()
        }

        // Relay bridge.sock -> stdout
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            while let frame = readFrame(from: sockFD) {
                if !writeAll(frame, to: STDOUT_FILENO) { break }
            }
            group.leave()
        }

        group.wait()
        return 0
    }

    private static func readFrame(from fd: Int32) -> Data? {
        var header = [UInt8](repeating: 0, count: 4)
        guard readExact(fd: fd, into: &header, count: 4) == 4 else { return nil }
        let length = header.withUnsafeBytes { UInt32(littleEndian: $0.load(as: UInt32.self)) }
        guard length > 0 && length <= maxFrameBytes else { return nil }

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

    private static func writeStructuredError(_ status: String) {
        let json = "{\"protocolVersion\":1,\"status\":\"\(status)\"}"
        let body = Data(json.utf8)
        var len = UInt32(body.count).littleEndian
        var frame = Data(bytes: &len, count: 4)
        frame.append(body)
        _ = writeAll(frame, to: STDOUT_FILENO)
    }
}

exit(BridgeHostShim.run())
