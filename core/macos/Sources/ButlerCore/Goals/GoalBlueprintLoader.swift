import Foundation

/// Why a blueprint was refused. `malformed` covers what the JSON Schema rejects (shape, types,
/// closed enums, limits); `semantic` covers `GoalBlueprintValidator` rules.
public enum GoalBlueprintError: Error, Equatable, Sendable {
    case malformed([String])
    case semantic([String])

    public var isSemantic: Bool { if case .semantic = self { true } else { false } }

    public var messages: [String] {
        switch self {
        case let .malformed(messages), let .semantic(messages): messages
        }
    }
}

/// Loads a blueprint from untrusted bytes: closed keys, then decoding, then field limits, then the
/// semantic rules. Bundled blueprints go through this too (ADR-0008: bundled data is still untrusted).
public enum GoalBlueprintLoader {
    public static let maxBytes = 512 * 1024

    public static func load(_ data: Data) -> Result<GoalBlueprint, GoalBlueprintError> {
        guard data.count <= maxBytes else { return .failure(.malformed(["blueprint is larger than \(maxBytes) bytes"])) }
        guard let json = try? JSONSerialization.jsonObject(with: data) else {
            return .failure(.malformed(["blueprint is not valid JSON"]))
        }
        let unknown = BlueprintShape.unknownKeys(in: json)
        guard unknown.isEmpty else { return .failure(.malformed(unknown)) }
        let blueprint: GoalBlueprint
        do {
            blueprint = try JSONDecoder().decode(GoalBlueprint.self, from: data)
        } catch {
            return .failure(.malformed(["blueprint does not match the schema: \(describe(error))"]))
        }
        let limits = BlueprintLimits.errors(in: blueprint)
        guard limits.isEmpty else { return .failure(.malformed(limits)) }
        let semantic = GoalBlueprintValidator.semanticErrors(blueprint)
        guard semantic.isEmpty else { return .failure(.semantic(semantic)) }
        return .success(blueprint)
    }

    private static func describe(_ error: Error) -> String {
        guard let decoding = error as? DecodingError else { return "unreadable value" }
        let path: [CodingKey]
        switch decoding {
        case let .keyNotFound(key, ctx): path = ctx.codingPath + [key]
        case let .typeMismatch(_, ctx), let .valueNotFound(_, ctx), let .dataCorrupted(ctx): path = ctx.codingPath
        @unknown default: path = []
        }
        let joined = path.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: "/")
        return joined.isEmpty ? "invalid value" : "invalid or missing value at \(joined)"
    }
}

/// Closed-object check (`additionalProperties: false`) over raw JSON, since Codable ignores extra keys.
enum BlueprintShape {
    private static let root: Set = ["id", "version", "name", "category", "summary", "outcomes", "discovery",
                                    "documents", "stages", "links", "governance"]
    private static let question: Set = ["id", "prompt", "help", "kind", "choices", "required"]
    private static let document: Set = ["id", "name", "kind", "sections"]
    private static let section: Set = ["id", "title", "guidance"]
    private static let stage: Set = ["id", "name", "summary", "dependsOn", "when", "tasks", "outputs",
                                     "professionalReview"]
    private static let condition: Set = ["answer", "in"]
    private static let task: Set = ["id", "name", "capability", "required", "inputs"]
    private static let link: Set = ["title", "url"]
    private static let governance: Set = ["maxRevisionsPerStage"]

    static func unknownKeys(in json: Any) -> [String] {
        guard let obj = json as? [String: Any] else { return ["blueprint must be a JSON object"] }
        var errors = extra(obj, root, at: "")
        for (i, q) in objects(obj["discovery"]).enumerated() { errors += extra(q, question, at: "discovery/\(i)") }
        for (i, d) in objects(obj["documents"]).enumerated() {
            errors += extra(d, document, at: "documents/\(i)")
            for (j, s) in objects(d["sections"]).enumerated() { errors += extra(s, section, at: "documents/\(i)/sections/\(j)") }
        }
        for (i, s) in objects(obj["stages"]).enumerated() {
            errors += extra(s, stage, at: "stages/\(i)")
            if let when = s["when"] as? [String: Any] { errors += extra(when, condition, at: "stages/\(i)/when") }
            for (j, t) in objects(s["tasks"]).enumerated() { errors += extra(t, task, at: "stages/\(i)/tasks/\(j)") }
        }
        for (i, l) in objects(obj["links"]).enumerated() { errors += extra(l, link, at: "links/\(i)") }
        if let gov = obj["governance"] as? [String: Any] { errors += extra(gov, governance, at: "governance") }
        return errors
    }

    private static func objects(_ value: Any?) -> [[String: Any]] {
        (value as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
    }

    private static func extra(_ obj: [String: Any], _ allowed: Set<String>, at path: String) -> [String] {
        obj.keys.filter { !allowed.contains($0) }.sorted().map { "\(path.isEmpty ? "<root>" : path): unknown key '\($0)'" }
    }
}

/// String lengths, item counts, identifiers, and link rules from the schema.
enum BlueprintLimits {
    static func errors(in bp: GoalBlueprint) -> [String] {
        var e = Collector()
        e.check(BlueprintText.isSlug(bp.id), "id must be a lowercase slug")
        e.check(BlueprintText.isSemver(bp.version), "version must be MAJOR.MINOR.PATCH")
        e.text(bp.name, 80, "name")
        e.text(bp.summary, 400, "summary")
        e.count(bp.outcomes, 1...12, "outcomes")
        bp.outcomes.forEach { e.text($0, 120, "outcome") }
        e.count(bp.discovery, 1...30, "discovery")
        bp.discovery.forEach { question($0, &e) }
        e.count(bp.documents, 1...30, "documents")
        bp.documents.forEach { document($0, &e) }
        e.count(bp.stages, 1...20, "stages")
        bp.stages.forEach { stage($0, &e) }
        e.count(bp.links ?? [], 0...10, "links")
        for link in bp.links ?? [] {
            e.text(link.title, 80, "link title")
            e.check(BlueprintText.isStaticHTTPSLink(link.url), "link '\(link.title)' must be https without query or fragment")
        }
        e.check((1...20).contains(bp.governance.maxRevisionsPerStage), "maxRevisionsPerStage must be 1–20")
        return e.messages
    }

    private static func question(_ q: GoalBlueprint.Question, _ e: inout Collector) {
        e.id(q.id, "question")
        e.text(q.prompt, 200, "question '\(q.id)' prompt")
        if let help = q.help { e.text(help, 300, "question '\(q.id)' help") }
        if let choices = q.choices {
            e.count(choices, 2...12, "question '\(q.id)' choices")
            e.unique(choices, "question '\(q.id)' choices")
            choices.forEach { e.text($0, 60, "choice") }
        }
    }

    private static func document(_ d: GoalBlueprint.DocumentSpec, _ e: inout Collector) {
        e.id(d.id, "document")
        e.text(d.name, 80, "document '\(d.id)' name")
        e.count(d.sections, 1...20, "document '\(d.id)' sections")
        for s in d.sections {
            e.id(s.id, "section")
            e.text(s.title, 80, "section '\(s.id)' title")
            if let guidance = s.guidance { e.text(guidance, 300, "section '\(s.id)' guidance") }
        }
    }

    private static func stage(_ s: GoalBlueprint.Stage, _ e: inout Collector) {
        e.id(s.id, "stage")
        e.text(s.name, 80, "stage '\(s.id)' name")
        e.text(s.summary, 300, "stage '\(s.id)' summary")
        e.count(s.dependsOn, 0...10, "stage '\(s.id)' dependsOn")
        e.unique(s.dependsOn, "stage '\(s.id)' dependsOn")
        s.dependsOn.forEach { e.id($0, "dependency") }
        if let cond = s.when {
            e.id(cond.answer, "condition answer")
            e.count(cond.values, 1...60, "stage '\(s.id)' condition values")
            e.unique(cond.values, "stage '\(s.id)' condition values")
            cond.values.forEach { e.text($0, 60, "condition value") }
        }
        e.count(s.tasks, 1...10, "stage '\(s.id)' tasks")
        for t in s.tasks {
            e.id(t.id, "task")
            e.text(t.name, 80, "task '\(t.id)' name")
            e.count(t.inputs, 0...12, "task '\(t.id)' inputs")
            e.unique(t.inputs.map(\.rawValue), "task '\(t.id)' inputs")
        }
        e.count(s.outputs, 0...5, "stage '\(s.id)' outputs")
        e.unique(s.outputs, "stage '\(s.id)' outputs")
        s.outputs.forEach { e.id($0, "output") }
        let topics = s.professionalReview ?? []
        e.count(topics, 0...4, "stage '\(s.id)' professionalReview")
        e.unique(topics.map(\.rawValue), "stage '\(s.id)' professionalReview")
    }

    private struct Collector {
        var messages: [String] = []
        mutating func check(_ ok: Bool, _ message: @autoclosure () -> String) { if !ok { messages.append(message()) } }
        mutating func text(_ value: String, _ max: Int, _ label: String) {
            check(BlueprintText.fits(value, max: max), "\(label) must be 1–\(max) characters")
        }
        mutating func id(_ value: String, _ label: String) {
            check(BlueprintText.isIdentifier(value), "\(label) id '\(value)' must match ^[a-z][a-z0-9_]*$")
        }
        mutating func count<T>(_ items: [T], _ range: ClosedRange<Int>, _ label: String) {
            check(range.contains(items.count), "\(label) must have \(range.lowerBound)–\(range.upperBound) items")
        }
        mutating func unique(_ items: [String], _ label: String) {
            check(Set(items).count == items.count, "\(label) must not repeat")
        }
    }
}
