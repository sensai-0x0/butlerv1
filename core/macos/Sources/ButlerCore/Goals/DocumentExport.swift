import Foundation

/// Renders goal documents as Markdown for export (guided-goals G5.5). Pure: writing the file is the
/// host's job, through the `goals.export_document` tool with approval.
public enum DocumentExport {
    public static func label(for provenance: Provenance) -> String {
        switch provenance {
        case .userProvided: "You told Butler"
        case .userUpload: "From your file"
        case .assumed: "Butler assumed"
        case .modelEstimate: "Estimated"
        case .recommendation: "Recommendation"
        case .deferred: "Not answered yet"
        }
    }

    /// One document, latest version, with section provenance and an assumptions appendix.
    public static func markdown(
        documentID: String, documents: [String: GoalDocument], goal: GoalInstance, blueprint: GoalBlueprint
    ) -> String? {
        guard let spec = blueprint.document(documentID), let version = documents[documentID]?.latest else { return nil }
        var lines = ["# \(spec.name)", "", "_\(goal.title) · version \(version.number)_", ""]
        for sectionSpec in spec.sections {
            guard let section = version.section(sectionSpec.id) else { continue }
            lines += ["## \(sectionSpec.title)", "", section.text, "", "> \(label(for: section.provenance))", ""]
        }
        lines += appendix(goal: goal, blueprint: blueprint, stage: blueprint.producer(of: documentID))
        return lines.joined(separator: "\n")
    }

    /// Every document in plan order, as one collection.
    public static func collection(
        documents: [String: GoalDocument], goal: GoalInstance, blueprint: GoalBlueprint
    ) -> String {
        let included = Set(goal.plan?.included ?? [])
        let parts = blueprint.documents.compactMap { spec -> String? in
            guard let producer = blueprint.producer(of: spec.id), included.contains(producer.id) else { return nil }
            return markdown(documentID: spec.id, documents: documents, goal: goal, blueprint: blueprint)
        }
        return parts.joined(separator: "\n---\n\n")
    }

    private static func appendix(goal: GoalInstance, blueprint: GoalBlueprint, stage: GoalBlueprint.Stage?) -> [String] {
        var lines = ["## Assumptions and answers", ""]
        for question in blueprint.discovery {
            guard let value = goal.answers[question.id] else { continue }
            lines.append("- **\(question.prompt)** \(value.text ?? "—") _(\(label(for: value.provenance)))_")
        }
        if let topics = stage?.professionalReview, !topics.isEmpty {
            let names = topics.map(\.rawValue).joined(separator: ", ")
            lines += ["", "> Get advice from a qualified professional before relying on this (\(names))."]
        }
        lines += ["", "_Provenance: “You told Butler” and “From your file” are confirmed by you; "
            + "“Estimated” and “Recommendation” were drafted and confirmed before approval._", ""]
        return lines
    }
}
