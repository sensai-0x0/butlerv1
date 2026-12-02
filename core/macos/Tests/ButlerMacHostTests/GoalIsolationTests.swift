import ButlerCore
@testable import ButlerMacHostKit
import CryptoKit
import Foundation
import Testing

/// ADR-0010 guards: goal memory stays a product store, apart from dev-time engineering intelligence,
/// off the bridge, and forgotten with local-learning consent.
@Suite("Goal memory isolation (guided-goals G7.5)")
struct GoalIsolationTests {
    private static let sourcesRoot = HostGoalFixtures.repoRoot.appendingPathComponent("core/macos/Sources")

    private func swiftSources(under relative: String) -> [(String, String)] {
        let root = Self.sourcesRoot.appendingPathComponent(relative)
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        return files.compactMap { url in (try? String(contentsOf: url, encoding: .utf8)).map { (url.lastPathComponent, $0) } }
    }

    @Test("goal code never references engineering intelligence, the network, or the bridge")
    func noForbiddenReferences() {
        let goalFiles = swiftSources(under: "ButlerCore/Goals") + swiftSources(under: "ButlerMacHost/Goals")
            + swiftSources(under: "ButlerMacHost/UI/Goals")
        #expect(goalFiles.count >= 20)
        let forbidden = ["engineering-intelligence", "butler_intelligence", "URLSession", "BridgeEnvelope",
                         "GeminiLLMClient", "NWConnection", "http://"]
        for (name, text) in goalFiles {
            for term in forbidden {
                #expect(!text.contains(term), "\(name) references \(term)")
            }
        }
    }

    @Test("withdrawing local-learning consent forgets goal episodes but keeps goals")
    func consentPurge() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("butler-iso-\(UUID().uuidString)")
        let store = try EncryptedStore(directoryURL: dir, encryptionKey: SymmetricKey(size: .bits256))
        let bp = try HostGoalFixtures.blueprint()
        try await store.saveGoal(GoalInstance(id: "g", blueprint: bp, title: "Kept", nowMs: 0))
        try await store.saveEpisode(GoalEpisode(goalID: "g", blueprintID: bp.id, blueprintVersion: bp.version,
                                                title: "Kept", completedAtMs: 1, confirmedAnswers: ["structure": "Company"],
                                                deferredOrAssumed: [], revisions: [:], includedStages: []))
        #expect(try await store.listEpisodes().count == 1)
        try await store.purgeAllInferredHistory() // what withdrawing learning consent calls
        #expect(try await store.listEpisodes().isEmpty)
        #expect(try await store.listGoals().map(\.id) == ["g"])
        try await store.saveEpisode(GoalEpisode(goalID: "g", blueprintID: bp.id, blueprintVersion: bp.version,
                                                title: "Kept", completedAtMs: 1, confirmedAnswers: [:],
                                                deferredOrAssumed: [], revisions: [:], includedStages: []))
        try await store.purgeAllLocalHistory() // "Delete local history"
        #expect(try await store.listEpisodes().isEmpty)
        try await store.saveEpisode(GoalEpisode(goalID: "g", blueprintID: bp.id, blueprintVersion: bp.version,
                                                title: "Kept", completedAtMs: 2, confirmedAnswers: [:],
                                                deferredOrAssumed: [], revisions: [:], includedStages: []))
        try await store.deleteGoal(id: "g")
        #expect(try await store.listEpisodes().isEmpty)
    }
}
