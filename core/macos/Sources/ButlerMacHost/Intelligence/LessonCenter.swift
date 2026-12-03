import ButlerCore
import ButlerIntelligenceHost
import Foundation

/// Lessons (ADR-0021): model-proposed lessons wait here, in memory only, for the person's decision.
/// Approving (optionally after editing) stores a sealed `LessonRecord`; declining leaves no trace but an audit
/// line. Audit lines and telemetry carry kind and length only, never the lesson text.
@MainActor
public final class LessonCenter: ObservableObject, LessonProposalSink {
    public struct Proposal: Identifiable, Equatable, Sendable {
        public let id: String
        public let kind: RuntimeLessonKind
        public let text: String
        public let sourceRefs: [String]
    }

    public static let maxPending = 20

    @Published public private(set) var proposals: [Proposal] = []
    @Published public private(set) var lessons: [LessonRecord] = []

    private let store: EncryptedStore?
    public var supervisor: SupervisorFeed?
    private var seen = Set<String>()
    private let now: @Sendable () -> Int64

    public init(store: EncryptedStore?, now: @escaping @Sendable () -> Int64 = LessonCenter.systemNowMs) {
        self.store = store
        self.now = now
    }

    public func load() async {
        lessons = (try? await store?.listLessons()) ?? []
    }

    // MARK: LessonProposalSink (model proposals via host.tool.propose → memory.note.propose)

    public func propose(_ proposal: RuntimeLessonProposal, proposalID: String) async -> LessonProposalOutcome {
        guard seen.insert(proposalID).inserted else { return .duplicate }  // idempotent on the tool-call id
        if SensitiveText.contains(proposal.text) { return .rejected(reason: "sensitive") }
        let normalized = LessonRecord.normalized(proposal.text)
        let pendingDuplicate = proposals.contains { LessonRecord.normalized($0.text) == normalized }
        if pendingDuplicate { return .duplicate }
        if (try? await store?.hasLesson(text: proposal.text)) == true { return .duplicate }
        guard proposals.count < Self.maxPending else { return .rejected(reason: "queue_full") }
        proposals.append(Proposal(id: proposalID, kind: proposal.kind, text: proposal.text, sourceRefs: proposal.sourceRefs))
        await audit("lesson.proposed", "Model proposed a \(proposal.kind.rawValue) (\(proposal.text.count) characters)")
        return .queued(proposalID: proposalID)
    }

    /// Person-only. An edited text is re-checked for sensitive content before it is stored.
    @discardableResult
    public func approve(_ proposalID: String, editedText: String? = nil) async -> Bool {
        guard let index = proposals.firstIndex(where: { $0.id == proposalID }) else { return false }
        let proposal = proposals[index]
        let text = (editedText ?? proposal.text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...500).contains(text.count), !SensitiveText.contains(text) else { return false }
        let lesson = LessonRecord(id: UUID().uuidString, kind: proposal.kind, text: text, sourceRefs: proposal.sourceRefs,
                                  origin: editedText == nil ? .proposed : .edited, createdAtMs: now())
        do {
            try await store?.saveLesson(lesson)
        } catch LessonStoreError.duplicate {
            proposals.remove(at: index)
            return false
        } catch {
            return false
        }
        proposals.remove(at: index)
        lessons.insert(lesson, at: 0)
        await supervisor?.record { [try $0.lessonDecided(editedText == nil ? "approved" : "edited_approved", kind: lesson.kind,
                                                         textLength: text.count, lessonID: lesson.id)] }
        await audit(editedText == nil ? "lesson.approved" : "lesson.approved_edited",
                    "Person approved a \(lesson.kind.rawValue) (\(text.count) characters)")
        return true
    }

    public func decline(_ proposalID: String) async {
        guard let proposal = proposals.first(where: { $0.id == proposalID }) else { return }
        proposals.removeAll { $0.id == proposalID }
        await supervisor?.record { [try $0.lessonDecided("declined", kind: proposal.kind, textLength: proposal.text.count,
                                                         lessonID: proposalID)] }
        await audit("lesson.declined", "Person declined a proposed \(proposal.kind.rawValue)")
    }

    public func delete(lessonID: String) async {
        guard let lesson = lessons.first(where: { $0.id == lessonID }) else { return }
        lessons.removeAll { $0.id == lessonID }
        try? await store?.deleteLesson(id: lessonID)
        await audit("lesson.deleted", "Person deleted a \(lesson.kind.rawValue)")
    }

    private func audit(_ type: String, _ summary: String) async {
        try? await store?.appendAuditEvent(AuditEvent(eventID: UUID().uuidString,
                                                      timestamp: ISO8601DateFormatter().string(from: Date()),
                                                      eventType: type, actor: "user", summary: summary))
    }

    public nonisolated static func systemNowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
}
