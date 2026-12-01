import ButlerCore
import CoreGraphics
import Foundation
import Testing

private func ctx(
    confidence: Double = 0.9,
    text: String = "Please find attached the report",
    role: ContextObject.TextBlock.Role = .editableText,
    sensitive: Bool = false,
    task: ContextObject.LikelyTask? = nil
) -> ContextObject {
    ContextObject(
        app: "Mail",
        bundleID: "com.apple.mail",
        surface: .composeWindow,
        textBlock: .init(id: "body", role: role, contentScope: .selection, text: text, selection: [0, text.utf16.count]),
        uiContext: .init(windowTitle: "New Message", visibleElements: ["body"], likelyTask: task),
        confidence: confidence,
        privacy: .init(sensitive: sensitive)
    )
}

@Suite("Interaction reducer (task-uiux 2.1)")
struct InteractionReducerTests {
    let reducer = InteractionReducer()

    @Test("dormant -> aware on supported context")
    func detect() {
        #expect(reducer.reduce(.dormant, .contextDetected(ctx())) == .aware(ctx()))
    }

    @Test("typing never promotes aware to offering")
    func typingNeverPromotes() {
        let c = ctx(confidence: 1)
        #expect(reducer.reduce(.aware(c), .trigger(.typing, c)) == .aware(c))
        #expect(reducer.reduce(.aware(c), .trigger(.substantialDraft(words: 39), c)) == .aware(c))
    }

    @Test("settled selection promotes by confidence band", arguments: [
        (0.59, false, false), (0.60, true, false), (0.84, true, false), (0.85, true, true)
    ])
    func confidenceBands(value: Double, offers: Bool, direct: Bool) {
        let c = ctx(confidence: value)
        let next = reducer.reduce(.aware(c), .trigger(.settledSelection, c))
        switch next {
        case let .offering(_, style):
            #expect(offers)
            if direct { #expect(style == .direct(.improve)) } else { #expect(style == .neutral) }
        default:
            #expect(!offers)
            #expect(next == .aware(c))
        }
    }

    @Test("dismissed context versions are not offered again")
    func suppression() {
        let c = ctx()
        #expect(reducer.reduce(.aware(c), .trigger(.settledSelection, c), suppressed: [c.versionKey]) == .aware(c))
    }

    @Test("offering -> working on chip open; escape returns to aware")
    func openAndEscape() {
        let c = ctx()
        let working = reducer.reduce(.offering(c, .neutral), .openChip)
        #expect(working == .working(WorkingSession(context: c, origin: .chip)))
        #expect(reducer.reduce(working, .escape) == .aware(c))
    }

    @Test("pause, revoked permission and sensitive content all go dormant",
          arguments: [InteractionEvent.pause, .permissionRevoked, .sensitiveContentDetected, .appDisabled])
    func toDormant(event: InteractionEvent) {
        let c = ctx()
        #expect(reducer.reduce(.offering(c, .neutral), event) == .dormant)
        #expect(reducer.reduce(.working(WorkingSession(context: c, origin: .chip)), event) == .dormant)
    }

    @Test("sensitive contexts never surface")
    func sensitiveNeverOffers() {
        let c = ctx(sensitive: true)
        #expect(reducer.reduce(.dormant, .contextDetected(c)) == .dormant)
        #expect(reducer.reduce(.aware(ctx()), .trigger(.settledSelection, c)) == .dormant)
    }

    @Test("hotkey with no context opens the palette; hotkey again closes")
    func hotkey() {
        let opened = reducer.reduce(.dormant, .hotkey)
        #expect(opened == .working(WorkingSession(context: nil, origin: .palette)))
        #expect(reducer.reduce(opened, .hotkey) == .dormant)
    }

    @Test("context changes do not interrupt working")
    func workingIsSticky() {
        let w = InteractionState.working(WorkingSession(context: ctx(), origin: .chip))
        #expect(reducer.reduce(w, .contextChanged) == w)
        #expect(reducer.reduce(w, .contextDetected(ctx(text: "other"))) == w)
    }

    @Test("result changes update the working session only")
    func results() {
        let w = InteractionState.working(WorkingSession(context: ctx(), origin: .chip))
        let next = reducer.reduce(w, .resultChanged(.thinking(.improve)))
        #expect(next == .working(WorkingSession(context: ctx(), origin: .chip, result: .thinking(.improve))))
        #expect(reducer.reduce(.aware(ctx()), .resultChanged(.idle)) == .aware(ctx()))
    }

    @Test("suggested action follows the likely task")
    func suggested() {
        #expect(AssistAction.suggested(for: ctx(task: .summarize)) == .extract)
        #expect(AssistAction.suggested(for: ctx(role: .staticText)) == .explain)
        #expect(AssistAction.suggested(for: ctx()) == .improve)
    }
}

@Suite("Confidence and sensitivity (task-uiux 4.3, 4.4)")
struct ContextJudgementTests {
    @Test("signals combine into documented bands")
    func scoring() {
        let scorer = ConfidenceScorer()
        let full = scorer.score(.init(appSupported: true, editable: true, hasSelection: true, selectionWords: 12, knownTask: true), app: "Mail")
        #expect(full.value == 0.9)
        #expect(full.band == .high)
        #expect(full.rationale.contains("Selected text in Mail"))

        let neutral = scorer.score(.init(appSupported: true, hasSelection: true, selectionWords: 12), app: "Notes")
        #expect(neutral.band == .medium)

        let tiny = scorer.score(.init(appSupported: true, hasSelection: true, selectionWords: 1), app: "Notes")
        #expect(tiny.band == .low)

        let unsupported = scorer.score(.init(hasSelection: true, selectionWords: 12), app: "Other")
        #expect(unsupported.band == .low)
    }

    @Test("environment only lowers confidence")
    func offlineLowers() {
        let scorer = ConfidenceScorer()
        let online = scorer.score(.init(appSupported: true, editable: true, hasSelection: true, selectionWords: 9), app: "A")
        let offline = scorer.score(.init(appSupported: true, editable: true, hasSelection: true, selectionWords: 9, offline: true), app: "A")
        #expect(offline.value < online.value)
    }

    @Test("secure fields, sensitive labels and password managers are sensitive")
    func sensitivity() {
        let c = SensitivityClassifier()
        #expect(c.isSensitive(.init(role: "AXTextField", subrole: "AXSecureTextField")))
        #expect(c.isSensitive(.init(role: "AXTextField", placeholder: "Card number")))
        #expect(c.isSensitive(.init(role: "AXTextField", identifier: "otp-input", bundleID: "com.apple.Safari")))
        #expect(c.isSensitive(.init(role: "AXTextField", roleDescription: "One-time code")))
        #expect(c.isSensitive(.init(role: "AXTextArea", bundleID: "com.1password.1password")))
        #expect(!c.isSensitive(.init(role: "AXTextArea", placeholder: "Message")))
        #expect(!c.isSensitive(.init(role: "AXTextArea", placeholder: "Spinach recipe")))
    }
}

@Suite("Preview, placement and contracts (task-uiux 8.1, 3.2, 1.2)")
struct PreviewTests {
    @Test("word diff keeps unchanged words and marks edits")
    func diff() {
        let segments = WordDiff.diff("Please find attached the report", "Please review the attached Q3 report")
        let rebuiltAfter = segments.compactMap { s -> String? in
            switch s { case let .same(t), let .added(t): return t; case .removed: return nil }
        }.joined()
        let rebuiltBefore = segments.compactMap { s -> String? in
            switch s { case let .same(t), let .removed(t): return t; case .added: return nil }
        }.joined()
        #expect(rebuiltAfter == "Please review the attached Q3 report")
        #expect(rebuiltBefore == "Please find attached the report")
        #expect(segments.first == .same("Please "))
        #expect(WordDiff.spokenSummary(segments).contains("Added: review"))
    }

    @Test("identical text yields a single unchanged segment")
    func diffIdentical() {
        #expect(WordDiff.diff("same text", "same text") == [.same("same text")])
        #expect(WordDiff.diff("", "") == [])
    }

    @Test("chip sits above the selection, flips below at the top edge, never overlaps")
    func placement() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: 160, height: 30)
        let mid = CGRect(x: 400, y: 400, width: 300, height: 18)
        let above = ChipPlacement.frame(for: size, anchor: mid, visible: visible)
        #expect(above.minY == mid.maxY + ChipPlacement.gap)
        #expect(!above.intersects(mid))

        let top = CGRect(x: 400, y: 870, width: 300, height: 18)
        let below = ChipPlacement.frame(for: size, anchor: top, visible: visible)
        #expect(below.maxY == top.minY - ChipPlacement.gap)
        #expect(!below.intersects(top))

        let rightEdge = CGRect(x: 1400, y: 400, width: 40, height: 18)
        #expect(ChipPlacement.frame(for: size, anchor: rightEdge, visible: visible).maxX <= visible.maxX)
    }

    @Test("accessibility rects flip into AppKit coordinates")
    func flip() {
        let r = ChipPlacement.fromAccessibility(CGRect(x: 10, y: 100, width: 50, height: 20), primaryHeight: 900)
        #expect(r == CGRect(x: 10, y: 780, width: 50, height: 20))
    }

    @Test("context object round-trips with snake_case keys and drops text when redacted")
    func contextCodable() throws {
        let original = ctx(task: .emailReply)
        let data = try JSONEncoder().encode(original)
        let json = try #require(String(data: data, encoding: .utf8))
        #expect(json.contains("\"text_block\""))
        #expect(json.contains("\"likely_task\":\"email_reply\""))
        #expect(try JSONDecoder().decode(ContextObject.self, from: data) == original)
        #expect(original.textBlock?.redacted().text == nil)
    }

    @Test("prompts are clipped and outputs cleaned")
    func prompts() {
        let long = String(repeating: "a", count: AssistPrompts.maxInputCharacters + 50)
        #expect(AssistPrompts.prompt(for: .explain, text: long).count < long.count + 100)
        #expect(AssistPrompts.clean("  \"Hello there\"  ") == "Hello there")
        #expect(AssistPrompts.clean("Plain") == "Plain")
    }

    @Test("only cloud status allows content off device")
    func privacy() {
        #expect(!PrivacyStatus.localOnly.allowsOffDevice)
        #expect(!PrivacyStatus.sensitive.allowsOffDevice)
        #expect(PrivacyStatus.cloud(provider: "Gemini").allowsOffDevice)
        #expect(PrivacyStatus.cloud(provider: "Gemini").detail.contains("Gemini"))
    }
}
