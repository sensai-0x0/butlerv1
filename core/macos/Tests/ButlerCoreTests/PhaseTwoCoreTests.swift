import ButlerCore
import Foundation
import Testing

@Suite("Context hierarchy (task-uiux 4.2)")
struct ContextHierarchyTests {
    @Test("explicit intent always overrides inferred levels")
    func explicitWins() {
        let r = ContextHierarchy.resolve(.init(
            explicitIntent: .extract, activeSurface: .emailReply, contentSemantics: .rewrite, taskPattern: .organize
        ))
        #expect(r.task == .extract)
        #expect(r.decidedBy == .explicitIntent)
    }

    @Test("falls through levels in order and skips unknown")
    func ordering() {
        #expect(ContextHierarchy.resolve(.init(activeSurface: .unknown, contentSemantics: .rewrite)).decidedBy == .contentSemantics)
        #expect(ContextHierarchy.resolve(.init(taskPattern: .organize)).task == .organize)
        #expect(ContextHierarchy.resolve(.init()).task == nil)
    }

    @Test("constraints only lower or block, never decide the task")
    func constraints() {
        let offline = ContextHierarchy.resolve(.init(activeSurface: .emailReply, constraints: [.offline]))
        #expect(offline.task == .emailReply)
        #expect(offline.penalty == 0.10)
        #expect(!offline.blocked)
        #expect(ContextHierarchy.resolve(.init(constraints: [.sensitiveContent])).blocked)
    }

    @Test("semantics heuristics recognise drafts, lists and long reading")
    func semantics() {
        #expect(ContextHierarchy.semantics(of: "Hi Sam, thanks for the notes", editable: true) == .emailReply)
        #expect(ContextHierarchy.semantics(of: "- one\n- two\n- three", editable: true) == .organize)
        #expect(ContextHierarchy.semantics(of: String(repeating: "word ", count: 130), editable: false) == .summarize)
        #expect(ContextHierarchy.semantics(of: "ok", editable: true) == nil)
    }
}

@Suite("Command palette (task-uiux 6.2)")
struct PaletteInterpreterTests {
    let selection = ContextObject(
        app: "Safari",
        surface: .webContent,
        textBlock: .init(id: "article", role: .staticText, contentScope: .selection, text: "Long article text"),
        confidence: 0.8
    )

    @Test("spec example becomes a plan with a save step that needs confirmation")
    func specExample() {
        let result = PaletteInterpreter.interpret("Summarize the open article into five bullets and save it to Notes", context: selection)
        guard case let .plan(plan) = result else { Issue.record("expected plan"); return }
        #expect(plan.steps == [.assist(.extract), .saveNote(title: "Key points from Safari")])
        #expect(plan.modifiesExternalState)
        #expect(plan.scope == "this selection in Safari")
    }

    @Test("read-only plans do not need confirmation")
    func readOnly() {
        guard case let .plan(plan) = PaletteInterpreter.interpret("explain this", context: selection) else {
            Issue.record("expected plan"); return
        }
        #expect(!plan.modifiesExternalState)
    }

    @Test("replace only applies to editable selections")
    func replace() {
        var editable = selection
        editable.textBlock?.role = .editableText
        guard case let .plan(plan) = PaletteInterpreter.interpret("rewrite and replace it", context: editable) else {
            Issue.record("expected plan"); return
        }
        #expect(plan.steps.contains(.replaceSelection))
        guard case let .plan(staticPlan) = PaletteInterpreter.interpret("rewrite and replace it", context: selection) else {
            Issue.record("expected plan"); return
        }
        #expect(!staticPlan.steps.contains(.replaceSelection))
    }

    @Test("unsupported or selection-less requests ask a specific question")
    func needsInput() {
        #expect(PaletteInterpreter.interpret("book me a flight", context: selection)
            == .needsInput(question: PaletteInterpreter.unsupportedQuestion))
        #expect(PaletteInterpreter.interpret("summarize", context: nil)
            == .needsInput(question: PaletteInterpreter.noSelectionQuestion))
    }
}
