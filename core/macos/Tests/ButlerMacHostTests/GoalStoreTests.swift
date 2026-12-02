import ButlerCore
@testable import ButlerMacHostKit
import CryptoKit
import Foundation
import GRDB
import Testing

enum HostGoalFixtures {
    static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static func blueprint(_ name: String = "full") throws -> GoalBlueprint {
        let url = repoRoot.appendingPathComponent("shared/schemas/fixtures/goal-blueprint/valid/\(name).json")
        return try GoalBlueprintLoader.load(try Data(contentsOf: url)).get()
    }
}

@Suite("Encrypted goal store (ADR-0010)")
struct GoalStoreTests {
    private func makeStore(_ dir: URL, key: SymmetricKey = SymmetricKey(size: .bits256)) throws -> EncryptedStore {
        try EncryptedStore(directoryURL: dir, encryptionKey: key)
    }

    private func tempDir() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("butler-goals-\(UUID().uuidString)")
    }

    @Test("goals persist sealed, reload with the same key, and delete")
    func roundTrip() async throws {
        let dir = tempDir()
        let key = SymmetricKey(size: .bits256)
        let bp = try HostGoalFixtures.blueprint()
        var goal = GoalInstance(id: "goal-1", blueprint: bp, title: "Secret consultancy plan", nowMs: 5)
        goal = try GoalStateMachine.apply(
            .answer(questionID: "business_idea", text: "Quantum bakery", provenance: .userProvided),
            to: goal, blueprint: bp, nowMs: 6
        ).get()

        let store = try makeStore(dir, key: key)
        try await store.saveGoal(goal)
        try await store.saveGoal(GoalInstance(id: "goal-0", blueprint: bp, title: "Older", nowMs: 1))
        #expect(try await store.listGoals().map(\.id) == ["goal-1", "goal-0"])

        let reopened = try makeStore(dir, key: key)
        #expect(try await reopened.loadGoal(id: "goal-1") == goal)

        let raw: [Data] = try await reopened.dbPool.read { db in try Data.fetchAll(db, sql: "SELECT payload FROM goals") }
        for blob in raw {
            #expect(blob.range(of: Data("Quantum bakery".utf8)) == nil, "answers must be sealed")
            #expect(blob.range(of: Data("Secret consultancy".utf8)) == nil, "titles must be sealed")
        }

        try await reopened.deleteGoal(id: "goal-1")
        #expect(try await reopened.loadGoal(id: "goal-1") == nil)
        try await reopened.deleteAllGoals()
        #expect(try await reopened.listGoals().isEmpty)
    }

    @Test("a goal outside the schema is refused on save and skipped on load")
    func failClosed() async throws {
        let dir = tempDir()
        let store = try makeStore(dir)
        let bp = try HostGoalFixtures.blueprint()
        var bad = GoalInstance(id: "bad", blueprint: bp, title: "Fine", nowMs: 0)
        bad.title = ""
        await #expect(throws: EncryptedStore.StoreError.invalidEnvelope) { try await store.saveGoal(bad) }

        // A row sealed under another key is unreadable and skipped, not fatal.
        let other = try makeStore(tempDir())
        let good = GoalInstance(id: "good", blueprint: bp, title: "Good", nowMs: 0)
        let foreign = try await other.seal(good)
        try await store.dbPool.write { db in
            try db.execute(sql: "INSERT INTO goals (id, updated_at_ms, payload) VALUES (?, ?, ?)",
                           arguments: ["foreign", 9, foreign])
        }
        try await store.saveGoal(good)
        #expect(try await store.listGoals().map(\.id) == ["good"])
        #expect(try await store.loadGoal(id: "foreign") == nil)
    }
}
