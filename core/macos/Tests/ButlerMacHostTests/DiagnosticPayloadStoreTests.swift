import Foundation
import Testing
@testable import ButlerMacHostKit

/// Observability O1: MetricKit crash and hang diagnostics are kept on this Mac only, owner-only, newest first.
struct DiagnosticPayloadStoreTests {
    private final class Clock: @unchecked Sendable {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        func advance() { now = now.addingTimeInterval(1) }
    }

    private func makeStore(capacity: Int = 3) -> (DiagnosticPayloadStore, URL, Clock) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("butler-diag-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("Diagnostics", isDirectory: true)
        let clock = Clock()
        return (DiagnosticPayloadStore(directory: dir, capacity: capacity) { clock.now }, dir, clock)
    }

    private func permissions(_ url: URL) throws -> Int {
        try #require(FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int)
    }

    @Test func savesOwnerOnlyFilesInAPrivateDirectory() throws {
        let (store, dir, _) = makeStore()
        let saved = try store.save(Data(#"{"crashDiagnostics":[]}"#.utf8))
        #expect(try permissions(dir) == 0o700)
        #expect(try permissions(saved) == 0o600)
        #expect(try Data(contentsOf: saved) == Data(#"{"crashDiagnostics":[]}"#.utf8))
    }

    @Test func keepsOnlyTheNewestPayloads() throws {
        let (store, _, clock) = makeStore(capacity: 3)
        for index in 0..<5 {
            _ = try store.save(Data("{\"n\":\(index)}".utf8))
            clock.advance()
        }
        let kept = try store.payloads().map { String(decoding: try Data(contentsOf: $0), as: UTF8.self) }
        #expect(kept == [#"{"n":2}"#, #"{"n":3}"#, #"{"n":4}"#])
    }

    @Test func refusesASymlinkedDirectory() throws {
        let (_, dir, _) = makeStore()
        let elsewhere = FileManager.default.temporaryDirectory.appendingPathComponent("butler-elsewhere-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dir.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: dir, withDestinationURL: elsewhere)
        let store = DiagnosticPayloadStore(directory: dir, capacity: 3)
        #expect(throws: (any Error).self) { try store.save(Data("{}".utf8)) }
    }

    @Test func emptyWhenNothingSaved() throws {
        let (store, _, _) = makeStore()
        #expect(try store.payloads().isEmpty)
    }
}
