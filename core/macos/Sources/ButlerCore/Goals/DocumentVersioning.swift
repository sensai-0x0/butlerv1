import Foundation

/// Pure operations on document history (guided-goals G5.2). Every function returns a new document.
public enum DocumentVersioning {
    /// Versions kept per document. The newest is always kept; older ones are pruned oldest first.
    public static let maxVersions = 20

    public enum VersionError: Error, Equatable, Sendable {
        case unknownSection(String)
        case emptySection(String)
        case sectionTooLong(String)
        case noVersion
        case unchanged
    }

    public struct SectionChange: Equatable, Sendable {
        public enum Kind: String, Sendable { case added, removed, changed }
        public let sectionID: String
        public let kind: Kind
        public let before: String?
        public let after: String?
    }

    /// Adds a version after checking every section belongs to `spec` and is within limits.
    public static func append(
        _ sections: [DocumentSection], to document: GoalDocument, spec: GoalBlueprint.DocumentSpec,
        capability: GoalCapability, generation: Int, nowMs: Int64
    ) -> Result<GoalDocument, VersionError> {
        let allowed = Set(spec.sections.map(\.id))
        for section in sections {
            guard allowed.contains(section.id) else { return .failure(.unknownSection(section.id)) }
            let text = section.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return .failure(.emptySection(section.id)) }
            guard text.count <= DocumentSection.maxTextLength else { return .failure(.sectionTooLong(section.id)) }
        }
        // Keep blueprint section order; a later duplicate id replaces an earlier one.
        let byID = Dictionary(sections.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        let ordered = spec.sections.compactMap { byID[$0.id] }
        if let latest = document.latest, latest.sections == ordered { return .failure(.unchanged) }
        let number = (document.latest?.number ?? 0) + 1
        let version = DocumentVersion(
            number: number, parent: document.latest?.number, createdAtMs: nowMs, generation: generation,
            capability: capability, sections: ordered
        )
        var next = document
        next.versions = pruned(document.versions + [version], keeping: document.approvedVersion)
        return .success(next)
    }

    /// The user edits one section: a new version where that section is `userProvided`.
    public static func edit(
        _ sectionID: String, text: String, in document: GoalDocument, spec: GoalBlueprint.DocumentSpec,
        generation: Int, nowMs: Int64
    ) -> Result<GoalDocument, VersionError> {
        var sections = document.latest?.sections ?? []
        let edited = DocumentSection(id: sectionID, text: text, provenance: .userProvided)
        if let index = sections.firstIndex(where: { $0.id == sectionID }) {
            sections[index] = edited
        } else {
            sections.append(edited)
        }
        return append(sections, to: document, spec: spec, capability: .userInput, generation: generation, nowMs: nowMs)
    }

    /// The user stands behind drafted sections without changing them: a new version where those
    /// sections become `userProvided`.
    public static func confirm(
        _ sectionIDs: Set<String>, in document: GoalDocument, spec: GoalBlueprint.DocumentSpec,
        generation: Int, nowMs: Int64
    ) -> Result<GoalDocument, VersionError> {
        guard let latest = document.latest else { return .failure(.noVersion) }
        if let missing = sectionIDs.sorted().first(where: { latest.section($0) == nil }) {
            return .failure(.unknownSection(missing))
        }
        let sections = latest.sections.map { section in
            sectionIDs.contains(section.id)
                ? DocumentSection(id: section.id, text: section.text, provenance: .userProvided) : section
        }
        return append(sections, to: document, spec: spec, capability: .userInput, generation: generation, nowMs: nowMs)
    }

    /// Section-level changes from `old` to `new`, in `new`'s order, removals last.
    public static func diff(from old: DocumentVersion?, to new: DocumentVersion) -> [SectionChange] {
        let before = Dictionary((old?.sections ?? []).map { ($0.id, $0.text) }, uniquingKeysWith: { a, _ in a })
        let afterIDs = Set(new.sections.map(\.id))
        let changes: [SectionChange] = new.sections.compactMap { section in
            guard let previous = before[section.id] else {
                return SectionChange(sectionID: section.id, kind: .added, before: nil, after: section.text)
            }
            return previous == section.text ? nil
                : SectionChange(sectionID: section.id, kind: .changed, before: previous, after: section.text)
        }
        let removed = (old?.sections ?? []).filter { !afterIDs.contains($0.id) }.map {
            SectionChange(sectionID: $0.id, kind: .removed, before: $0.text, after: nil)
        }
        return changes + removed
    }

    /// The version the latest should be compared with: the approved one when there is newer work,
    /// otherwise the latest's parent. Nil for a first draft.
    public static func comparisonBase(_ document: GoalDocument) -> DocumentVersion? {
        guard let latest = document.latest else { return nil }
        if let approved = document.approvedVersion, approved != latest.number, let version = document.version(approved) {
            return version
        }
        return latest.parent.flatMap(document.version)
    }

    /// Drops the oldest versions beyond `maxVersions`, never the newest or the approved one.
    static func pruned(_ versions: [DocumentVersion], keeping approved: Int?) -> [DocumentVersion] {
        var kept = versions
        while kept.count > maxVersions,
              let index = kept.dropLast().firstIndex(where: { $0.number != approved }) {
            kept.remove(at: index)
        }
        return kept
    }
}
