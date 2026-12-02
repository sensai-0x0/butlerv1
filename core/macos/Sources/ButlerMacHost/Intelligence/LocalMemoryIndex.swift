import AppKit
import ButlerCore
import ButlerIntelligenceHost
import CryptoKit
import Foundation

/// Read-only memory over the person's own material (P5.2): saved conversations, project records,
/// approved goals, and notes in authorized folders. Lexical, deterministic ranking. Source refs are
/// opaque (`note:<hash>`, `project:<id>`, …); only this index can turn one back into a location.
public actor LocalMemoryIndex: MemoryIndexPort {
    private let store: EncryptedStore
    private let notes: LocalMarkdownNotesConnector
    private let validator = SafeValidator()
    private var notePaths: [String: String] = [:]  // opaque ref → path, for reveal only

    static let stopwords: Set<String> = ["the", "and", "for", "with", "that", "this", "what", "about", "from",
                                         "have", "did", "was", "were", "are", "our", "you", "your", "how", "why"]
    static let sensitivePatterns: [NSRegularExpression] = [
        #"\b(?:\d[ -]?){13,19}\b"#, #"\b[A-Z]{2}\d{2}[A-Z0-9]{11,30}\b"#, #"\b\d{3}-\d{2}-\d{4}\b"#,
        #"(?i)\b(password|passcode|passport|pin code|social security|tax file number|api[_ -]?key)\b"#,
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    public init(store: EncryptedStore, notes: LocalMarkdownNotesConnector) {
        self.store = store
        self.notes = notes
    }

    public func search(query: String, limit: Int) async throws -> [MemoryHit] {
        let terms = Self.terms(query)
        guard !terms.isEmpty else { return [] }
        var candidates: [(score: Int, hit: MemoryHit)] = []
        func consider(id: String, title: String, body: String, ref: String) {
            let score = Self.score(title: title, body: body, terms: terms)
            guard score > 0 else { return }
            let snippet = Self.snippet(body, terms: terms)
            candidates.append((score, MemoryHit(id: id, title: title, snippet: snippet, sourceRef: ref,
                                                sensitive: Self.isSensitive(title + "\n" + body))))
        }
        for record in (try? await store.listConversations()) ?? [] where record.saved {
            let turns = (try? await store.listConversationTurns(conversationID: record.id)) ?? []
            consider(id: "conversation:\(record.id)", title: record.title ?? "Saved conversation",
                     body: turns.map(\.text).joined(separator: "\n"), ref: "conversation:\(record.id)")
        }
        for project in (try? await store.listProjectRecords()) ?? [] {
            let body = [project.status, project.owner, project.decisions, project.risks,
                        project.actionItems?.joined(separator: "; ")].compactMap { $0 }.joined(separator: "\n")
            consider(id: "project:\(project.id)", title: project.project, body: body, ref: "project:\(project.id)")
        }
        for goal in (try? await store.listSuggestedGoals()) ?? [] {
            consider(id: "goal:\(goal.id)", title: goal.title,
                     body: goal.objective + "\n" + goal.steps.map(\.title).joined(separator: "\n"), ref: "goal:\(goal.id)")
        }
        var notePathsFound: [String] = []
        for term in terms.prefix(5) {  // the connector matches one substring, so search per term
            for path in await notes.searchNotes(query: term) where !notePathsFound.contains(path) {
                notePathsFound.append(path)
            }
        }
        for path in notePathsFound.prefix(50) {
            guard let text = try? await notes.readNote(at: path) else { continue }
            let ref = "note:" + Self.digest(path)
            notePaths[ref] = path
            consider(id: ref, title: URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent, body: text, ref: ref)
        }
        return candidates.sorted { ($0.score, $1.hit.id) > ($1.score, $0.hit.id) }.prefix(limit).map(\.hit)
    }

    /// Opens a note source in its default app after re-validating it is inside an authorized folder.
    @discardableResult
    public func reveal(_ sourceRef: String) async -> Bool {
        guard let path = notePaths[sourceRef],
              let verified = try? validator.validateFilePath(path, within: await notes.listAuthorizedFolders()) else {
            return false
        }
        await MainActor.run { _ = NSWorkspace.shared.open(URL(fileURLWithPath: verified)) }
        return true
    }

    // MARK: - Ranking helpers (pure, tested)

    static func terms(_ query: String) -> [String] {
        let words = query.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
        var seen = Set<String>()
        return words.filter { $0.count >= 3 && !stopwords.contains($0) && seen.insert($0).inserted }
    }

    static func score(title: String, body: String, terms: [String]) -> Int {
        let t = title.lowercased(), b = body.lowercased()
        return terms.reduce(0) { $0 + (t.contains($1) ? 3 : 0) + (b.contains($1) ? 1 : 0) }
    }

    static func snippet(_ body: String, terms: [String], radius: Int = 400) -> String {
        let lower = body.lowercased()
        guard let hit = terms.compactMap({ lower.range(of: $0) }).first else { return String(body.prefix(radius * 2)) }
        let offset = lower.distance(from: lower.startIndex, to: hit.lowerBound)
        let start = body.index(body.startIndex, offsetBy: max(0, offset - radius))
        let end = body.index(start, offsetBy: min(radius * 2, body.distance(from: start, to: body.endIndex)))
        return String(body[start..<end])
    }

    static func isSensitive(_ text: String) -> Bool {
        let range = NSRange(text.startIndex..., in: text)
        return sensitivePatterns.contains { $0.firstMatch(in: text, range: range) != nil }
    }

    static func digest(_ path: String) -> String {
        SHA256.hash(data: Data(path.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}
