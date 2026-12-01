import Foundation

/// One step of an interpreted command (docs/butler-uiux.md "Command-first").
public enum PaletteStep: Equatable, Sendable {
    case assist(AssistAction)
    case replaceSelection
    case saveNote(title: String)

    public var modifiesExternalState: Bool {
        switch self {
        case .assist: return false
        case .replaceSelection, .saveNote: return true
        }
    }

    public var summary: String {
        switch self {
        case .assist(.explain): return "Explain the selected text"
        case .assist(.improve): return "Write a clearer version of the selected text"
        case .assist(.extract): return "List the key points of the selected text"
        case .replaceSelection: return "Replace the selection with the result"
        case let .saveNote(title): return "Create a new note named “\(title)” in your Butler notes folder"
        }
    }
}

public struct PalettePlan: Equatable, Sendable {
    public var steps: [PaletteStep]
    /// Plain-language affected scope ("this selection in Mail").
    public var scope: String

    public init(steps: [PaletteStep], scope: String) {
        self.steps = steps
        self.scope = scope
    }

    /// Confirmation is mandatory whenever this is true.
    public var modifiesExternalState: Bool { steps.contains { $0.modifiesExternalState } }
    public var needsSelection: Bool { steps.contains { if case .assist = $0 { return true }; return false } }
}

public enum PaletteInterpretation: Equatable, Sendable {
    case plan(PalettePlan)
    case needsInput(question: String)
}

/// Rule-based interpreter for palette instructions. Deliberately small: it only promises what
/// Phase 2 can do, and asks a specific question for anything else instead of guessing.
public enum PaletteInterpreter {
    public static let unsupportedQuestion =
        "Butler can explain, improve, or list the key points of your selection, and save the result as a note. Which would you like?"
    public static let noSelectionQuestion = "Select the text you want Butler to work on, then try again."

    public static func interpret(_ instruction: String, context: ContextObject?) -> PaletteInterpretation {
        let text = instruction.lowercased()
        guard let action = action(in: text) else { return .needsInput(question: unsupportedQuestion) }
        guard let context, context.textBlock?.text?.isEmpty == false else {
            return .needsInput(question: noSelectionQuestion)
        }

        var steps: [PaletteStep] = [.assist(action)]
        let wantsReplace = ["replace", "apply", "in place", "overwrite"].contains { text.contains($0) }
        if wantsReplace, action != .explain, context.textBlock?.role == .editableText {
            steps.append(.replaceSelection)
        }
        if text.contains("note") || text.contains("save") {
            steps.append(.saveNote(title: noteTitle(for: action, app: context.app)))
        }
        return .plan(PalettePlan(steps: steps, scope: "this selection in \(context.app)"))
    }

    private static func action(in text: String) -> AssistAction? {
        let rules: [(AssistAction, [String])] = [
            (.extract, ["summar", "key point", "bullet", "extract", "tl;dr", "tldr"]),
            (.improve, ["improve", "rewrite", "polish", "clearer", "fix", "reword", "edit"]),
            (.explain, ["explain", "what does", "what is", "meaning", "clarify"])
        ]
        return rules.first { _, keywords in keywords.contains { text.contains($0) } }?.0
    }

    static func noteTitle(for action: AssistAction, app: String) -> String {
        switch action {
        case .explain: return "Explanation from \(app)"
        case .improve: return "Revision from \(app)"
        case .extract: return "Key points from \(app)"
        }
    }
}
