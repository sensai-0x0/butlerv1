import ApplicationServices
import ButlerCore
import Foundation

/// The blocking part of reading a selection. Runs on the reader's background queue.
/// Order matters: sensitivity is decided from structure before any text is read.
public enum SelectionReading {
    private static let editableRoles: Set<String> = ["AXTextArea", "AXTextField", "AXComboBox", "AXSearchField"]
    private static let mailBundles: Set<String> = ["com.apple.mail", "com.microsoft.Outlook"]

    static func read(_ input: ReadInput) -> SelectionRead {
        let app = AXElement.application(pid: input.pid)
        guard let focused = app.element(kAXFocusedUIElementAttribute) else { return .none }

        let traits = ElementTraits(
            role: focused.string(kAXRoleAttribute) ?? "",
            subrole: focused.string(kAXSubroleAttribute),
            roleDescription: focused.string(kAXRoleDescriptionAttribute),
            identifier: focused.string(kAXIdentifierAttribute),
            placeholder: focused.string(kAXPlaceholderValueAttribute),
            bundleID: input.bundleID
        )
        if SensitivityClassifier().isSensitive(traits) { return .sensitive }

        guard let text = focused.string(kAXSelectedTextAttribute),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              text.utf16.count <= AccessibilityReader.maxSelectionCharacters,
              let range = focused.range(kAXSelectedTextRangeAttribute) else { return .none }

        let editable = editableRoles.contains(traits.role) || focused.isSettable(kAXSelectedTextAttribute)
        let words = text.split(whereSeparator: \.isWhitespace).count
        // Levels 2–3 of the context hierarchy; explicit intent (level 1) arrives later via the palette.
        let resolved = ContextHierarchy.resolve(ContextEvidence(
            activeSurface: editable && input.bundleID.map(mailBundles.contains) == true ? .emailReply : nil,
            contentSemantics: ContextHierarchy.semantics(of: text, editable: editable)
        ))
        let task = resolved.task
        let score = ConfidenceScorer().score(
            ContextSignals(
                appSupported: input.supported,
                editable: editable,
                hasSelection: true,
                selectionWords: words,
                knownTask: task != nil
            ),
            app: input.appName
        )
        let windowTitle = app.element(kAXFocusedWindowAttribute)?.string(kAXTitleAttribute)
        let context = ContextObject(
            app: input.appName,
            bundleID: input.bundleID,
            surface: task == .emailReply ? .composeWindow : (editable ? .editableText : .staticText),
            textBlock: .init(
                id: traits.identifier ?? traits.role,
                role: editable ? .editableText : .staticText,
                contentScope: .selection,
                text: text,
                caret: range.location + range.length,
                selection: [range.location, range.length]
            ),
            uiContext: .init(windowTitle: windowTitle, visibleElements: [traits.role], likelyTask: task),
            confidence: score.value,
            rationale: score.rationale,
            privacy: .init(retention: .sessionOnly, sensitive: false)
        )
        let axRect = focused.bounds(for: range).flatMap { $0.isEmpty ? nil : $0 } ?? focused.frame()
        let anchor = axRect.map { ChipPlacement.fromAccessibility($0, primaryHeight: input.primaryHeight) }
        return .selection(SelectionSnapshot(context: context, anchor: anchor, element: focused, range: range, pid: input.pid))
    }

    public enum WriteResult: Equatable, Sendable {
        case written
        case selectionChanged
        case notWritable
    }

    /// Replaces exactly `range` with `text`, after confirming the selection still holds `expected`.
    static func replace(in element: AXElement, range: CFRange, expected: String, with text: String) -> WriteResult {
        guard element.isSettable(kAXSelectedTextAttribute) else { return .notWritable }
        guard let current = element.range(kAXSelectedTextRangeAttribute),
              current.location == range.location, current.length == range.length,
              element.string(kAXSelectedTextAttribute) == expected else { return .selectionChanged }
        return element.set(kAXSelectedTextAttribute, text as CFString) ? .written : .notWritable
    }

    /// Selects `range` then writes `text` over it; used by Undo to restore the original.
    static func restore(in element: AXElement, range: CFRange, expected: String, with text: String) -> WriteResult {
        guard element.setRange(kAXSelectedTextRangeAttribute, range) else { return .notWritable }
        return replace(in: element, range: range, expected: expected, with: text)
    }
}
