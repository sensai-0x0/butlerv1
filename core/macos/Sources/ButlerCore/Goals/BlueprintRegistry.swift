import Foundation

/// One raw blueprint file: a display name (file name, never a path) and its bytes.
public struct BlueprintSourceEntry: Sendable, Equatable {
    public let name: String
    public let data: Data

    public init(name: String, data: Data) {
        self.name = name
        self.data = data
    }
}

/// Where bundled blueprints come from. The Mac host reads the app bundle; tests use memory.
public protocol BlueprintSource: Sendable {
    func load() throws -> [BlueprintSourceEntry]
}

/// The read-only catalogue of validated blueprints. Built once; never changes at runtime
/// (ADR-0010: learnings propose new versions through the build step, they never patch this).
public struct BlueprintRegistry: Sendable {
    /// Every accepted blueprint, keyed by id then version.
    private let byID: [String: [String: GoalBlueprint]]
    /// File names that failed validation or repeated an id and version. Names only, no content.
    public let rejected: [String]
    /// True when the source itself could not be read.
    public let sourceFailed: Bool

    public init(source: BlueprintSource) {
        let entries: [BlueprintSourceEntry]
        do {
            entries = try source.load()
        } catch {
            self.init(byID: [:], rejected: [], sourceFailed: true)
            return
        }
        var byID: [String: [String: GoalBlueprint]] = [:]
        var rejected: [String] = []
        for entry in entries.sorted(by: { $0.name < $1.name }) {
            guard case let .success(blueprint) = GoalBlueprintLoader.load(entry.data),
                  byID[blueprint.id]?[blueprint.version] == nil
            else {
                rejected.append(entry.name)
                continue
            }
            byID[blueprint.id, default: [:]][blueprint.version] = blueprint
        }
        self.init(byID: byID, rejected: rejected, sourceFailed: false)
    }

    private init(byID: [String: [String: GoalBlueprint]], rejected: [String], sourceFailed: Bool) {
        self.byID = byID
        self.rejected = rejected
        self.sourceFailed = sourceFailed
    }

    /// The latest version of every blueprint, sorted by name then id.
    public func list() -> [GoalBlueprint] {
        byID.keys.compactMap(latest(id:)).sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }

    public func latest(id: String) -> GoalBlueprint? {
        byID[id]?.values.max { Self.isNewer($1.version, than: $0.version) }
    }

    public func blueprint(id: String, version: String) -> GoalBlueprint? {
        byID[id]?[version]
    }

    /// Numeric semver comparison. Inputs are already validated by the loader.
    public static func isNewer(_ lhs: String, than rhs: String) -> Bool {
        let a = lhs.split(separator: ".").map { Int($0) ?? 0 }
        let b = rhs.split(separator: ".").map { Int($0) ?? 0 }
        return a.lexicographicallyPrecedes(b) == false && a != b
    }
}
