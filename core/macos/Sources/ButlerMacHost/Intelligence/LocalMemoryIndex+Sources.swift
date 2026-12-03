import ButlerCore
import ButlerIntelligenceHost
import Foundation

/// One searchable unit, already labelled with its product memory tier.
struct MemoryDocument: Sendable {
    let ref: String
    let title: String
    let body: String
    let tier: MemoryTier
}

/// Per-tier collectors (ADR-0021). Each reads only what its tier needs; failures leave that source out.
extension LocalMemoryIndex {
    static let maxHistoryEntries = 200
    static let maxNotes = 50

    func episodicDocuments() async -> [MemoryDocument] {
        var docs: [MemoryDocument] = []
        for record in (try? await store.listConversations()) ?? [] where record.saved {
            let turns = (try? await store.listConversationTurns(conversationID: record.id)) ?? []
            docs.append(.init(ref: "conversation:\(record.id)", title: record.title ?? "Saved conversation",
                              body: turns.map(\.text).joined(separator: "\n"), tier: .episodic))
        }
        for goal in (try? await store.listSuggestedGoals()) ?? [] {
            docs.append(.init(ref: "goal:\(goal.id)", title: goal.title,
                              body: goal.objective + "\n" + goal.steps.map(\.title).joined(separator: "\n"),
                              tier: .episodic))
        }
        for goal in (try? await store.listGoals()) ?? [] {
            docs.append(.init(ref: "guided-goal:\(goal.id)", title: goal.title, body: goal.title, tier: .episodic))
        }
        for entry in (try? await store.listHistory(limit: Self.maxHistoryEntries)) ?? [] {
            docs.append(.init(ref: "history:\(entry.id)", title: entry.app, body: entry.summary, tier: .episodic))
        }
        return docs
    }

    func semanticDocuments(terms: [String]) async -> [MemoryDocument] {
        var docs: [MemoryDocument] = []
        for project in (try? await store.listProjectRecords()) ?? [] {
            let body = [project.status, project.owner, project.decisions, project.risks,
                        project.actionItems?.joined(separator: "; ")].compactMap { $0 }.joined(separator: "\n")
            docs.append(.init(ref: "project:\(project.id)", title: project.project, body: body, tier: .semantic))
        }
        for lesson in (try? await store.listLessons()) ?? [] {
            docs.append(.init(ref: "lesson:\(lesson.id)", title: lesson.kind.rawValue.capitalized,
                              body: lesson.text, tier: .semantic))
        }
        docs += await noteDocuments(terms: terms)
        return docs
    }

    func proceduralDocuments() async -> [MemoryDocument] {
        var docs: [MemoryDocument] = []
        for routine in (try? await store.listRoutines()) ?? [] {
            docs.append(.init(ref: "routine:\(routine.id)", title: routine.name,
                              body: routine.steps.map(\.summary).joined(separator: "\n"), tier: .procedural))
        }
        for workflow in (try? await store.listWorkflows()) ?? [] {
            docs.append(.init(ref: "workflow:\(workflow.workflowID)", title: workflow.name,
                              body: ([workflow.trigger] + workflow.steps.map(\.purpose)).joined(separator: "\n"),
                              tier: .procedural))
        }
        return docs
    }

    private func noteDocuments(terms: [String]) async -> [MemoryDocument] {
        var paths: [String] = []
        for term in terms.prefix(5) {  // the connector matches one substring, so search per term
            for path in await notes.searchNotes(query: term) where !paths.contains(path) {
                paths.append(path)
            }
        }
        var docs: [MemoryDocument] = []
        for path in paths.prefix(Self.maxNotes) {
            guard let text = try? await notes.readNote(at: path) else { continue }
            let ref = "note:" + Self.digest(path)
            notePaths[ref] = path
            docs.append(.init(ref: ref, title: URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent,
                              body: text, tier: .semantic))
        }
        return docs
    }
}
