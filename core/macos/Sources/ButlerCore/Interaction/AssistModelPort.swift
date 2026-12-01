import Foundation

public enum ModelAvailability: Equatable, Sendable {
    case available
    case unavailable(reason: String)
}

/// Where assist actions run. Phase 1 binds this to an on-device model only
/// (docs/butler-uiux.md "Local-only processing for selected text").
public protocol AssistModelPort: Sendable {
    /// The privacy status this model implies; must be `.localOnly` for Phase 1.
    var privacy: PrivacyStatus { get }
    func availability() async -> ModelAvailability
    func run(_ action: AssistAction, text: String) async throws -> String
}

/// Prompt text per action. Kept in the core so it is reviewed and tested like any contract.
public enum AssistPrompts {
    public static let instructions = """
    You help a person with text they selected on their Mac. Work only with the text given. \
    Never add facts that are not in it. Reply with the result only: no preamble, no quotes, no commentary.
    """

    /// Caps prompt size so a huge selection cannot stall the on-device model.
    public static let maxInputCharacters = 8_000

    public static func prompt(for action: AssistAction, text: String) -> String {
        let clipped = String(text.prefix(maxInputCharacters))
        switch action {
        case .explain:
            return "Explain what this text means in two or three plain sentences:\n\n\(clipped)"
        case .improve:
            return "Rewrite this text to be clearer and more specific. Keep its meaning, tone, language and length roughly the same:\n\n\(clipped)"
        case .extract:
            return "List the key points of this text as short bullet lines starting with \"• \". At most seven bullets:\n\n\(clipped)"
        }
    }

    /// Trims model chatter so the preview shows only the result.
    public static func clean(_ output: String) -> String {
        var text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        for wrapper in ["\"", "“", "”", "```"] where text.hasPrefix(wrapper) && text.hasSuffix(wrapper) && text.count > 2 * wrapper.count {
            text = String(text.dropFirst(wrapper.count).dropLast(wrapper.count))
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
