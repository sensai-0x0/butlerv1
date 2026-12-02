import Foundation

/// Deterministic checks on documents (guided-goals G5.4). Blocking issues stop a stage from being
/// approved; warnings are shown but never block.
public enum DocumentChecks {
    public enum Issue: Equatable, Hashable, Sendable {
        /// The producing stage has no draft for this document yet.
        case missingDocument(document: String)
        case missingSection(document: String, section: String)
        /// Drafted text the user has not confirmed or edited.
        case unconfirmedSection(document: String, section: String)
        /// The same labelled figure differs between documents (warning).
        case figureMismatch(label: String, documents: [String], values: [String])

        public var isBlocking: Bool {
            if case .figureMismatch = self { return false }
            return true
        }
    }

    /// Issues that stop `stageID` from being approved: every output document needs a version with
    /// every section present and stood behind by the user.
    public static func approvalIssues(
        for stageID: String, documents: [String: GoalDocument], blueprint: GoalBlueprint
    ) -> [Issue] {
        guard let stage = blueprint.stage(stageID) else { return [] }
        return stage.outputs.flatMap { docID -> [Issue] in
            guard let spec = blueprint.document(docID) else { return [] }
            guard let latest = documents[docID]?.latest else { return [.missingDocument(document: docID)] }
            return spec.sections.compactMap { sectionSpec -> Issue? in
                guard let section = latest.section(sectionSpec.id) else {
                    return .missingSection(document: docID, section: sectionSpec.id)
                }
                return section.provenance.isConfirmed ? nil
                    : .unconfirmedSection(document: docID, section: sectionSpec.id)
            }
        }
    }

    /// Lines shaped `Label: number` (e.g. "Hourly rate: $150") that disagree across documents.
    /// Compares the latest version of each document; labels are case-insensitive.
    public static func figureMismatches(in documents: [String: GoalDocument]) -> [Issue] {
        var figures: [String: [(doc: String, value: String)]] = [:]
        var labels: [String: String] = [:]
        for docID in documents.keys.sorted() {
            guard let latest = documents[docID]?.latest else { continue }
            for (label, value) in latest.sections.flatMap({ labelledFigures($0.text) }) {
                let key = label.lowercased()
                labels[key] = labels[key] ?? label
                figures[key, default: []].append((docID, value))
            }
        }
        return figures.keys.sorted().compactMap { key in
            let entries = figures[key] ?? []
            let docs = entries.map(\.doc)
            guard Set(entries.map(\.value)).count > 1, Set(docs).count > 1 else { return nil }
            return .figureMismatch(label: labels[key] ?? key, documents: docs, values: entries.map(\.value))
        }
    }

    /// `Label: $1,500.00` → ("Label", "1500.00"). Labels are 2–40 characters; one figure per line.
    static func labelledFigures(_ text: String) -> [(String, String)] {
        text.split(separator: "\n").compactMap { rawLine in
            let line = rawLine.trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "-*• "))
            guard let colon = line.firstIndex(of: ":") else { return nil }
            let label = line[..<colon].trimmingCharacters(in: .whitespaces)
            let rest = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            let firstWord = rest.split(separator: " ").first.map(String.init) ?? ""
            guard (2...40).contains(label.count), let plain = GoalDiscovery.normalisedNumber(firstWord),
                  let number = Decimal(string: plain, locale: Locale(identifier: "en_US_POSIX"))
            else { return nil }
            return (label, "\(number)") // canonical: 1200.00 and 1,200 compare equal
        }
    }
}
