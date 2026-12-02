import ButlerCore
import Foundation
import Testing

private struct FakeSource: BlueprintSource {
    var entries: [BlueprintSourceEntry]
    var failure: Error?
    func load() throws -> [BlueprintSourceEntry] {
        if let failure { throw failure }
        return entries
    }
}

private struct Unreadable: Error {}

private func entry(_ name: String, _ data: Data) -> BlueprintSourceEntry { .init(name: name, data: data) }

private func minimal(version: String) throws -> Data {
    var json = try #require(
        try JSONSerialization.jsonObject(with: GoalFixtures.data("valid", "minimal")) as? [String: Any]
    )
    json["version"] = version
    return try JSONSerialization.data(withJSONObject: json)
}

@Suite("Blueprint registry")
struct BlueprintRegistryTests {
    @Test("loads valid blueprints and excludes invalid ones by name only")
    func excludesInvalid() throws {
        let source = FakeSource(entries: [
            entry("full.json", try GoalFixtures.data("valid", "full")),
            entry("cycle.json", try GoalFixtures.data("invalid-semantic", "cycle")),
            entry("bad_semver.json", try GoalFixtures.data("invalid", "bad_semver"))
        ])
        let registry = BlueprintRegistry(source: source)
        #expect(registry.list().map(\.id) == ["fixture-business"])
        #expect(registry.rejected == ["bad_semver.json", "cycle.json"])
    }

    @Test("lists the latest version of each blueprint, sorted by name")
    func latestVersions() throws {
        let registry = BlueprintRegistry(source: FakeSource(entries: [
            entry("a.json", try minimal(version: "0.9.0")),
            entry("b.json", try minimal(version: "0.10.0")),
            entry("c.json", try GoalFixtures.data("valid", "full"))
        ]))
        #expect(registry.list().map(\.name) == ["Establish a business (fixture)", "Minimal"])
        #expect(registry.latest(id: "minimal")?.version == "0.10.0")
        #expect(registry.blueprint(id: "minimal", version: "0.9.0")?.version == "0.9.0")
        #expect(registry.blueprint(id: "minimal", version: "1.0.0") == nil)
        #expect(registry.latest(id: "missing") == nil)
    }

    @Test("a repeated id and version keeps the first and rejects the rest")
    func duplicateVersion() throws {
        let data = try minimal(version: "1.0.0")
        let registry = BlueprintRegistry(source: FakeSource(entries: [entry("one.json", data), entry("two.json", data)]))
        #expect(registry.list().count == 1)
        #expect(registry.rejected == ["two.json"])
    }

    @Test("an unreadable source yields an empty registry, not a crash")
    func unreadableSource() {
        let registry = BlueprintRegistry(source: FakeSource(entries: [], failure: Unreadable()))
        #expect(registry.list().isEmpty)
        #expect(registry.sourceFailed)
    }

    @Test("semantic versions compare numerically")
    func semverOrder() {
        #expect(BlueprintRegistry.isNewer("0.10.0", than: "0.9.9"))
        #expect(BlueprintRegistry.isNewer("2.0.0", than: "1.99.99"))
        #expect(!BlueprintRegistry.isNewer("1.0.0", than: "1.0.0"))
    }
}
