import Foundation
import Testing
@testable import ButlerIntelligenceHost

/// Observability O1 (docs/observability.md): runtime and Supervisor stderr reaches unified logging,
/// but only lines that are provably shape-only. Everything else is counted and dropped, never logged.
struct RuntimeLogForwarderTests {
    private final class Sink: @unchecked Sendable {
        var lines: [(RuntimeLogLine.Level, String)] = []
    }

    private func forwarder() -> (RuntimeLogForwarder, Sink) {
        let sink = Sink()
        return (RuntimeLogForwarder { level, message in sink.lines.append((level, message)) }, sink)
    }

    private let valid = #"2026-12-03 10:42:07,123 INFO {"event":"exit","code":"0","count":12}"#

    @Test func parsesTheRuntimeFormat() throws {
        let line = try #require(RuntimeLogLine.parse(valid))
        #expect(line.level == .info)
        #expect(line.message == #"{"code":"0","count":12,"event":"exit"}"#)
    }

    @Test func mapsEveryPythonLevel() {
        let levels: [(String, RuntimeLogLine.Level)] = [("DEBUG", .debug), ("INFO", .info), ("WARNING", .warning),
                                                        ("ERROR", .error), ("CRITICAL", .fault)]
        for (name, level) in levels {
            let line = RuntimeLogLine.parse("2026-12-03 10:42:07,123 \(name) {\"event\":\"x\"}")
            #expect(line?.level == level)
        }
    }

    @Test func rejectsAnythingThatIsNotProvablyShape() {
        let rejected = [
            "Traceback (most recent call last):",
            "2026-12-03 10:42:07,123 INFO not json",
            #"2026-12-03 10:42:07,123 INFO {"event":"exit","prompt":"tell me everything"}"#,
            #"2026-12-03 10:42:07,123 INFO {"event":"exit","reason":{"nested":true}}"#,
            #"2026-12-03 10:42:07,123 INFO {"event":"exit","reason":"\#(String(repeating: "a", count: 65))"}"#,
            #"2026-12-03 10:42:07,123 INFO {"event":"Exit Now"}"#,
            #"2026-12-03 10:42:07,123 INFO {"code":"0"}"#,
            #"2026-12-03 10:42:07,123 TRACE {"event":"exit"}"#,
            #"2026-12-03 10:42:07,123 INFO ["event"]"#
        ]
        for line in rejected {
            #expect(RuntimeLogLine.parse(line) == nil, "should reject: \(line.prefix(60))")
        }
    }

    @Test func forwardsCompleteLinesAcrossChunks() {
        let (forwarder, sink) = forwarder()
        let bytes = Data((valid + "\n" + valid).utf8)
        forwarder.ingest(bytes.prefix(20))
        #expect(sink.lines.isEmpty)
        forwarder.ingest(bytes.dropFirst(20))
        #expect(sink.lines.count == 1)
        forwarder.ingest(Data("\n".utf8))
        #expect(sink.lines.count == 2)
        #expect(forwarder.dropped == 0)
    }

    @Test func countsAndDropsBadLinesWithoutLoggingThem() {
        let (forwarder, sink) = forwarder()
        let canary = "CANARY-NOT-A-SECRET-7f3a91"
        forwarder.ingest(Data("Traceback: value=\(canary)\n\(valid)\n".utf8))
        #expect(sink.lines.count == 1)
        #expect(forwarder.dropped == 1)
        #expect(!sink.lines.contains { $0.1.contains(canary) })
    }

    @Test func overlongLinesAreDroppedAndTheStreamRecovers() {
        let (forwarder, sink) = forwarder()
        forwarder.ingest(Data(String(repeating: "x", count: RuntimeLogForwarder.maxLineBytes + 10).utf8))
        forwarder.ingest(Data("\n\(valid)\n".utf8))
        #expect(forwarder.dropped == 1)
        #expect(sink.lines.count == 1)
    }

    @Test func allowListMatchesThePythonRuntime() throws {
        let source = try String(contentsOf: Self.repoRoot
            .appendingPathComponent("core/intelligence/src/butler_runtime/diagnostics.py"), encoding: .utf8)
        let block = try #require(source.range(of: #"ALLOWED_KEYS = frozenset\(\{[^}]*\}\)"#, options: .regularExpression))
        let keys = Set(source[block].matches(of: /"([a-z_]+)"/).map { String($0.1) })
        #expect(keys == RuntimeLogLine.allowedKeys)
    }

    private static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
}
