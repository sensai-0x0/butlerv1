import Foundation
import os

/// One validated diagnostics line from a Python sidecar's stderr (`butler_runtime.diagnostics`).
///
/// The format is `YYYY-MM-DD HH:MM:SS,mmm LEVEL {json}`. A line is accepted only if the JSON is a flat object
/// with a lowercase `event` name and otherwise only allow-listed keys whose values are scalars, with strings
/// capped at 64 characters: the same rules the runtime applies before writing. The message is re-serialised
/// from the parsed object, so what gets logged is exactly what was checked.
public struct RuntimeLogLine: Equatable, Sendable {
    public enum Level: Equatable, Sendable {
        case debug, info, warning, error, fault
    }

    /// Mirrors `ALLOWED_KEYS` in `core/intelligence/src/butler_runtime/diagnostics.py` (a test keeps them equal).
    public static let allowedKeys: Set<String> = [
        "method", "request_id", "frame_id", "profile", "provider", "model", "code", "error_class",
        "latency_ms", "input_tokens", "output_tokens", "bytes", "count", "version", "attempt", "reason"
    ]
    static let maxStringLength = 64

    public let level: Level
    public let message: String

    public static func parse(_ line: some StringProtocol) -> RuntimeLogLine? {
        // Regex isn't Sendable, so the patterns are built per call rather than stored statically.
        let pattern = /^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2},\d{3} (DEBUG|INFO|WARNING|ERROR|CRITICAL) (\{.*\})$/
        let eventName = /^[a-z][a-z0-9_.]{0,63}$/
        guard let match = String(line).wholeMatch(of: pattern),
              let level = level(String(match.1)),
              let object = try? JSONSerialization.jsonObject(with: Data(match.2.utf8)) as? [String: Any],
              let event = object["event"] as? String, event.wholeMatch(of: eventName) != nil,
              object.allSatisfy({ key, value in key == "event" || (allowedKeys.contains(key) && isScalar(value)) }),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]),
              let message = String(data: data, encoding: .utf8)
        else { return nil }
        return RuntimeLogLine(level: level, message: message)
    }

    private static func level(_ name: String) -> Level? {
        switch name {
        case "DEBUG": .debug
        case "INFO": .info
        case "WARNING": .warning
        case "ERROR": .error
        case "CRITICAL": .fault
        default: nil
        }
    }

    private static func isScalar(_ value: Any) -> Bool {
        switch value {
        case is NSNull, is NSNumber: true
        case let string as String: string.count <= maxStringLength
        default: false
        }
    }
}

/// Splits a sidecar's stderr into lines and forwards the valid ones. Thread-safe: the pipe's readability
/// handler calls `ingest` on a background queue.
public final class RuntimeLogForwarder: @unchecked Sendable {
    public typealias Sink = @Sendable (RuntimeLogLine.Level, String) -> Void

    /// Longer lines can't be diagnostics; they are dropped whole.
    public static let maxLineBytes = 4096

    private let sink: Sink
    private let lock = NSLock()
    private var buffer = Data()
    private var discardingOverlong = false
    private var droppedCount = 0

    public init(sink: @escaping Sink) {
        self.sink = sink
    }

    /// Unified logging under `com.metacogna.butler` with one category per sidecar (`runtime`, `supervisor`).
    /// Validated lines are public; they contain only allow-listed shape fields.
    public convenience init(category: String) {
        let logger = Logger(subsystem: "com.metacogna.butler", category: category)
        self.init { level, message in
            switch level {
            case .debug: logger.debug("\(message, privacy: .public)")
            case .info: logger.info("\(message, privacy: .public)")
            case .warning: logger.warning("\(message, privacy: .public)")
            case .error: logger.error("\(message, privacy: .public)")
            case .fault: logger.fault("\(message, privacy: .public)")
            }
        }
    }

    /// Lines that failed validation or were too long. They are never logged.
    public var dropped: Int {
        lock.withLock { droppedCount }
    }

    public func ingest(_ chunk: Data) {
        let lines: [Data] = lock.withLock {
            buffer.append(chunk)
            var complete: [Data] = []
            while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                let line = buffer[buffer.startIndex..<newline]
                buffer.removeSubrange(buffer.startIndex...newline)
                if discardingOverlong {
                    discardingOverlong = false
                } else if line.count > Self.maxLineBytes {
                    droppedCount += 1
                } else {
                    complete.append(Data(line))
                }
            }
            if buffer.count > Self.maxLineBytes {
                buffer.removeAll(keepingCapacity: false)
                if !discardingOverlong { droppedCount += 1 }
                discardingOverlong = true
            }
            return complete
        }
        for line in lines {
            guard let text = String(data: line, encoding: .utf8),
                  let parsed = RuntimeLogLine.parse(text.trimmingCharacters(in: .init(charactersIn: "\r")))
            else {
                lock.withLock { droppedCount += 1 }
                continue
            }
            sink(parsed.level, parsed.message)
        }
    }
}
