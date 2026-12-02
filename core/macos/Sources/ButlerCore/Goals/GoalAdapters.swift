import Foundation

/// Deterministic draft from the user's own answers: each section restates its guidance and the
/// relevant facts. No model; always available. Output is a `recommendation` until confirmed.
public struct TemplateFillAdapter: CapabilityAdapter {
    public let capability: GoalCapability = .templateFill
    public init() {}
    public func isAvailable() async -> Bool { true }

    public func run(_ request: CapabilityRequest) async throws -> CapabilityResult {
        let facts = request.answers.map { "- \($0.prompt) \($0.text)" + ($0.provenance == .assumed ? " (assumed)" : "") }
        let drafts = request.targets.reduce(into: [String: [DocumentSection]]()) { drafts, spec in
            drafts[spec.id] = spec.sections.map { section in
                let lead = section.guidance ?? "\(section.title) for \(request.goalTitle)."
                let body = facts.isEmpty ? "To confirm: the details for this section." : "Based on your answers:\n" + facts.joined(separator: "\n")
                return DocumentSection(id: section.id, text: "\(lead)\n\n\(body)", provenance: .recommendation)
            }
        }
        return CapabilityResult(drafts: drafts)
    }
}

/// Deterministic checklist: one unchecked item per section, from its guidance or title.
public struct ChecklistAdapter: CapabilityAdapter {
    public let capability: GoalCapability = .checklist
    public init() {}
    public func isAvailable() async -> Bool { true }

    public func run(_ request: CapabilityRequest) async throws -> CapabilityResult {
        let drafts = request.targets.reduce(into: [String: [DocumentSection]]()) { drafts, spec in
            drafts[spec.id] = spec.sections.map { section in
                let item = section.guidance ?? section.title
                return DocumentSection(id: section.id, text: "- [ ] \(item)", provenance: .recommendation)
            }
        }
        return CapabilityResult(drafts: drafts)
    }
}

/// Deterministic consistency check across the documents this task reads (G5.4.2). Produces notes,
/// never document text.
public struct ReconcileAdapter: CapabilityAdapter {
    public let capability: GoalCapability = .reconcileDocuments
    public init() {}
    public func isAvailable() async -> Bool { true }

    public func run(_ request: CapabilityRequest) async throws -> CapabilityResult {
        let documents = request.sources.reduce(into: [String: GoalDocument]()) { docs, source in
            let sections = source.sections.enumerated().map { index, part in
                DocumentSection(id: "s\(index)", text: part.text, provenance: .userProvided)
            }
            docs[source.name] = GoalDocument(goalID: "reconcile", specID: "doc", versions: [
                DocumentVersion(number: 1, parent: nil, createdAtMs: 0, generation: 0, capability: .userInput, sections: sections)
            ])
        }
        let notes = DocumentChecks.figureMismatches(in: documents).compactMap { issue -> String? in
            guard case let .figureMismatch(label, docs, values) = issue else { return nil }
            let pairs = zip(docs, values).map { "\($0): \($1)" }.joined(separator: "; ")
            return "“\(label)” differs between documents (\(pairs))."
        }
        return CapabilityResult(notes: notes.isEmpty ? ["No conflicting figures found."] : notes)
    }
}

/// Text generation, bound to the on-device model on the Mac (ADR-0009). Never a cloud model.
public protocol GoalModelPort: Sendable {
    func isAvailable() async -> Bool
    func generate(instructions: String, prompt: String) async throws -> String
}

/// Prompts for goal drafting. Kept in the core so they are reviewed and tested like contracts.
public enum GoalPrompts {
    public static let maxInputCharacters = 6_000

    public static let instructions = """
    You help a person draft one section of a planning document. Use only the facts given. \
    When a fact is missing, write "To confirm:" and say what is needed. Do not invent figures, names or sources. \
    Never write a number, price, date, percentage or count unless it appears in the facts; write "To confirm:" instead. \
    Do not give legal, tax, insurance or financial advice; say where a qualified professional should check. \
    Reply with the section text only: no preamble, no headings.
    """

    public static func section(
        _ section: GoalBlueprint.Section, of document: GoalBlueprint.DocumentSpec, request: CapabilityRequest
    ) -> String {
        var parts = ["Goal: \(request.goalTitle)", "Document: \(document.name)", "Section: \(section.title)"]
        if let guidance = section.guidance { parts.append("Guidance: \(guidance)") }
        if !request.answers.isEmpty {
            parts.append("Facts from the person:\n" + request.answers.map {
                "- \($0.prompt) \($0.text)" + ($0.provenance == .assumed ? " (an assumption)" : "")
            }.joined(separator: "\n"))
        }
        for source in request.sources {
            parts.append("From \(source.name):\n" + source.sections.map { "\($0.title): \($0.text)" }.joined(separator: "\n"))
        }
        if request.task.capability == .summariseSources {
            parts.append("Task: summarise only the material above for this section.")
        }
        return String(parts.joined(separator: "\n\n").prefix(maxInputCharacters))
    }

    /// Trims model chatter so only the section text remains: a leading "Here is…" line and a
    /// leading line that only repeats the section heading are dropped.
    public static func clean(_ output: String, sectionTitle: String? = nil) -> String {
        var text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["Sure, ", "Sure! ", "Here is ", "Here's "] where text.hasPrefix(prefix) {
            if let newline = text.firstIndex(of: "\n") { text = String(text[text.index(after: newline)...]) }
        }
        if let sectionTitle {
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            if let first = lines.first, isHeadingEcho(String(first), of: sectionTitle) {
                text = lines.dropFirst().joined(separator: "\n")
            }
        }
        return text.trimmingCharacters(in: CharacterSet(charactersIn: "\"“” \n"))
    }

    /// "## Constraints:", "**Constraints**", and "Constraints" all echo the heading "Constraints".
    public static func isHeadingEcho(_ line: String, of title: String) -> Bool {
        let strip = CharacterSet(charactersIn: "#*_:-").union(.whitespaces)
        return line.trimmingCharacters(in: strip).lowercased() == title.trimmingCharacters(in: strip).lowercased()
    }
}

/// Drafts each target section with the model, one section at a time (on-device context limits,
/// G4.3.2). Output is a `modelEstimate` until the user confirms or edits it (G4.3.3).
public struct ModelDraftAdapter: CapabilityAdapter {
    public let capability: GoalCapability
    private let model: any GoalModelPort

    /// `capability` must be `.draftSection` or `.summariseSources`.
    public init(capability: GoalCapability, model: any GoalModelPort) {
        precondition(capability == .draftSection || capability == .summariseSources)
        self.capability = capability
        self.model = model
    }

    public func isAvailable() async -> Bool { await model.isAvailable() }

    public func run(_ request: CapabilityRequest) async throws -> CapabilityResult {
        var drafts: [String: [DocumentSection]] = [:]
        for spec in request.targets {
            var sections: [DocumentSection] = []
            for section in spec.sections {
                try Task.checkCancellation()
                let output = try await model.generate(
                    instructions: GoalPrompts.instructions,
                    prompt: GoalPrompts.section(section, of: spec, request: request)
                )
                let text = GoalPrompts.clean(output, sectionTitle: section.title)
                guard !text.isEmpty else { continue }
                sections.append(DocumentSection(id: section.id, text: String(text.prefix(DocumentSection.maxTextLength)),
                                                provenance: .modelEstimate))
            }
            drafts[spec.id] = sections
        }
        return CapabilityResult(drafts: drafts)
    }
}
