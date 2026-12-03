import Foundation

/// Keeps MetricKit diagnostic payloads (crashes, hangs, CPU and disk exceptions) on this Mac only
/// (docs/observability.md, O1). They hold call stacks and exception codes, not user content, and nothing
/// sends them anywhere: a later, user-initiated "Export diagnostics" is the only way out.
public struct DiagnosticPayloadStore: Sendable {
    public static let defaultCapacity = 20

    public static var defaultDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Butler/Diagnostics", isDirectory: true)
    }

    private let directory: URL
    private let capacity: Int
    private let now: @Sendable () -> Date

    public init(directory: URL = DiagnosticPayloadStore.defaultDirectory, capacity: Int = defaultCapacity,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory
        self.capacity = max(1, capacity)
        self.now = now
    }

    /// Writes one payload (owner-only) and prunes all but the newest `capacity`.
    @discardableResult
    public func save(_ json: Data) throws -> URL {
        try preparePrivateDirectory()
        let millis = Int64(now().timeIntervalSince1970 * 1000)
        let file = directory.appendingPathComponent("diagnostic-\(millis)-\(UUID().uuidString.prefix(8)).json")
        try json.write(to: file, options: [.withoutOverwriting])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        try prune()
        return file
    }

    /// Stored payloads, oldest first.
    public func payloads() throws -> [URL] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("diagnostic-") && $0.pathExtension == "json" }
            .sorted { Self.sortKey($0) < Self.sortKey($1) }
    }

    private func prune() throws {
        let all = try payloads()
        for stale in all.dropLast(capacity) {
            try FileManager.default.removeItem(at: stale)
        }
    }

    /// Millisecond timestamp from the file name; ties keep name order.
    private static func sortKey(_ url: URL) -> (Int64, String) {
        let parts = url.deletingPathExtension().lastPathComponent.split(separator: "-")
        return (parts.count > 1 ? Int64(parts[1]) ?? 0 : 0, url.lastPathComponent)
    }

    /// Creates the directory owner-only; refuses a symlink or a directory owned by someone else.
    private func preparePrivateDirectory() throws {
        let manager = FileManager.default
        if let type = try? manager.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType,
           type == .typeSymbolicLink {
            throw CocoaError(.fileWriteNoPermission)
        }
        try manager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let owner = try manager.attributesOfItem(atPath: directory.path)[.ownerAccountID] as? Int
        guard owner == Int(getuid()) else { throw CocoaError(.fileWriteNoPermission) }
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
    }
}
