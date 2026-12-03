import ButlerCore
import ButlerIntelligenceHost
@testable import ButlerMacHostKit
import CryptoKit
import Foundation
import Testing

/// Lessons (ADR-0021), tiered memory and the reasoning card's presentation helpers.
@MainActor
@Suite(.serialized) struct LessonsHostTests {
    func makeStore() throws -> (EncryptedStore, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("butler-lessons-\(UUID().uuidString)")
        return (try EncryptedStore(directoryURL: dir, encryptionKey: SymmetricKey(size: .bits256)), dir)
    }

    func proposal(_ text: String, kind: RuntimeLessonKind = .decision) -> RuntimeLessonProposal {
        RuntimeLessonProposal(kind: kind, text: text, sourceRefs: ["note:1"])
    }

    @Test func approvedLessonsAreSealedDeduplicatedAndDeletable() async throws {
        let (store, dir) = try makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let lesson = LessonRecord(id: "l1", kind: .fact, text: "Sam owns pricing", sourceRefs: [], origin: .proposed, createdAtMs: 1)
        try await store.saveLesson(lesson)
        await #expect(throws: LessonStoreError.duplicate) {
            try await store.saveLesson(LessonRecord(id: "l2", kind: .fact, text: "  sam OWNS   pricing ", sourceRefs: [],
                                                    origin: .edited, createdAtMs: 2))
        }
        #expect(try await store.listLessons() == [lesson])
        #expect(try await store.hasLesson(text: "SAM owns pricing"))
        let raw = try Data(contentsOf: dir.appendingPathComponent("butler.sqlite"))
        #expect(raw.range(of: Data("Sam owns pricing".utf8)) == nil)  // sealed, and the dedupe key is keyed
        try await store.deleteLesson(id: "l1")
        #expect(try await store.listLessons().isEmpty)
    }

    @Test func proposalsWaitForThePersonAndAreChecked() async throws {
        let (store, dir) = try makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let center = LessonCenter(store: store, now: { 5 })
        #expect(await center.propose(proposal("Prefer annual pricing"), proposalID: "p1") == .queued(proposalID: "p1"))
        #expect(await center.propose(proposal("Prefer annual pricing"), proposalID: "p1") == .duplicate)
        #expect(await center.propose(proposal("prefer  ANNUAL pricing"), proposalID: "p2") == .duplicate)
        #expect(await center.propose(proposal("My password is hunter2"), proposalID: "p3") == .rejected(reason: "sensitive"))
        #expect(try await store.listLessons().isEmpty)  // nothing stored before approval
        #expect(center.proposals.map(\.id) == ["p1"])

        #expect(await center.approve("p1"))
        #expect(center.lessons.first?.origin == .proposed && center.proposals.isEmpty)
        #expect(await center.propose(proposal("Prefer annual pricing"), proposalID: "p4") == .duplicate)  // already stored

        _ = await center.propose(proposal("Launch on Mondays"), proposalID: "p5")
        #expect(!(await center.approve("p5", editedText: "Use passport 123")))  // edited text re-checked
        #expect(await center.approve("p5", editedText: "Launch on Tuesdays"))
        #expect(center.lessons.first?.text == "Launch on Tuesdays" && center.lessons.first?.origin == .edited)

        _ = await center.propose(proposal("Draft in British English"), proposalID: "p6")
        await center.decline("p6")
        #expect(try await store.listLessons().count == 2)

        let audit = try await store.listAuditEvents()
        #expect(audit.contains { $0.eventType == "lesson.declined" })
        #expect(!audit.contains { $0.summary.contains("Tuesdays") || $0.summary.contains("annual") })
        await center.delete(lessonID: center.lessons[0].id)
        #expect(try await store.listLessons().count == 1)
    }

    @Test func queueIsBounded() async {
        let center = LessonCenter(store: nil)
        for n in 0..<LessonCenter.maxPending { _ = await center.propose(proposal("Lesson \(n)"), proposalID: "p\(n)") }
        #expect(await center.propose(proposal("One more"), proposalID: "extra") == .rejected(reason: "queue_full"))
    }

    @Test func memoryIsOrganisedInTiers() async throws {
        let (store, dir) = try makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        try await store.saveLesson(LessonRecord(id: "l1", kind: .decision, text: "Expenses go to finance weekly",
                                                sourceRefs: [], origin: .proposed, createdAtMs: 1))
        try await store.saveRoutine(Routine(name: "Expenses", trigger: .manual, steps: [.saveNote(title: "Expenses log")],
                                            manualCompletions: 0, createdAtMs: 1), updatedAt: "2026-12-03T00:00:00Z")
        try await store.appendHistory(HistoryEntry(atMs: 1, app: "Numbers", summary: "Edited expenses sheet"))
        let index = LocalMemoryIndex(store: store, notes: LocalMarkdownNotesConnector(authorizedFolders: []))
        let all = try await index.search(query: "expenses", limit: 10)
        #expect(Set(all.map(\.memoryTier)) == [.semantic, .procedural, .episodic])
        #expect(all.first { $0.sourceRef.hasPrefix("lesson:") }?.memoryTier == .semantic)
        let procedural = try await index.search(query: "expenses", limit: 10, tiers: [.procedural])
        #expect(procedural.map(\.sourceRef).allSatisfy { $0.hasPrefix("routine:") } && procedural.count == 1)
    }

    @Test func lessonToolIsOfferedOnlyWithLearning() {
        let tools = [RuntimeToolDefinition(name: "memory.search", description: "d", inputSchema: [:]),
                     RuntimeToolDefinition(name: "memory.note.propose", description: "d", inputSchema: [:])]
        #expect(IntelligenceRuntimeController.offered(tools, learning: false).map(\.name) == ["memory.search"])
        #expect(IntelligenceRuntimeController.offered(tools, learning: true).count == 2)
    }

    @Test func reasoningCardGroupsByTierAndCuesQuietly() {
        let sources = [RuntimeSourceRef(id: "a", sourceRef: "note:1", title: "Pricing", memoryTier: .semantic),
                       RuntimeSourceRef(id: "b", sourceRef: "routine:1", title: "Expenses", memoryTier: .procedural)]
        let card = RuntimeReasoningCard(basedOn: [.init(sourceIndex: 2, memoryTier: .procedural),
                                                  .init(sourceIndex: 1, memoryTier: .semantic),
                                                  .init(sourceIndex: nil, memoryTier: .working)],
                                        assumptions: [], confidence: .medium, openQuestions: ["Which year?"], nextStep: nil)
        let groups = ReasoningCardView.groups(card, sources: sources)
        #expect(groups.map(\.0) == [.working, .semantic, .procedural] && groups[2].1 == [2])
        let view = ReasoningCardView(card: card, sources: sources, onReveal: { _ in }, onAsk: { _ in })
        #expect(view.cue == ButlerCopy.cardCue(confidence: ButlerCopy.confidenceMedium, count: "2"))
    }
}
