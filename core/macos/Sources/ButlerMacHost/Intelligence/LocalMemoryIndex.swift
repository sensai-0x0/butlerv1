import AppKit
import ButlerCore
import ButlerIntelligenceHost
import CryptoKit
import Foundation

/// Read-only memory over the person's own material (P5.2), organised in product memory tiers (ADR-0008):
/// episodic (saved conversations, goals, history), semantic (projects, notes, approved lessons) and procedural
/// (routines, workflows). Lexical, deterministic ranking. Source refs are opaque (`note:<hash>`, `project:<id>`,
/// …); only this index can turn one back into a location.
public actor LocalMemoryIndex: MemoryIndexPort {
    let store: EncryptedStore
    let notes: LocalMarkdownNotesConnector
    private let validator = SafeValidator()
    var notePaths: [String: String] = [:]  // opaque ref → path, for reveal only

    static let stopwords: Set<String> = ["the", "and", "for", "with", "that", "this", "what", "about", "from",
                                         "have", "did", "was", "were", "are", "our", "you", "your", "how", "why"]

    public init(store: EncryptedStore, notes: LocalMarkdownNotesConnector) {
        self.store = store
        self.notes = notes
    }

    public func search(query: String, limit: Int) async throws -> [MemoryHit] {
        try await search(query: query, limit: limit, tiers: nil)
    }

    /// Collectors for tiers outside `tiers` are skipped entirely, so a procedural question never scans notes.
    public func search(query: String, limit: Int, tiers: Set<MemoryTier>?) async throws -> [MemoryHit] {
        let terms = Self.terms(query)
        guard !terms.isEmpty else { return [] }
        let wanted = tiers ?? Set(MemoryTier.searchable)
        var documents: [MemoryDocument] = []
        if wanted.contains(.episodic) { documents += await episodicDocuments() }
        if wanted.contains(.semantic) { documents += await semanticDocuments(terms: terms) }
        if wanted.contains(.procedural) { documents += await proceduralDocuments() }
        let ranked: [(score: Int, hit: MemoryHit)] = documents.compactMap { doc in
            let score = Self.score(title: doc.title, body: doc.body, terms: terms)
            guard score > 0 else { return nil }
            return (score, MemoryHit(id: doc.ref, title: doc.title, snippet: Self.snippet(doc.body, terms: terms),
                                     sourceRef: doc.ref, sensitive: SensitiveText.contains(doc.title + "\n" + doc.body),
                                     memoryTier: doc.tier))
        }
        return ranked.sorted { ($0.score, $1.hit.id) > ($1.score, $0.hit.id) }.prefix(limit).map(\.hit)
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

    static func isSensitive(_ text: String) -> Bool { SensitiveText.contains(text) }

    static func digest(_ path: String) -> String {
        SHA256.hash(data: Data(path.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}
