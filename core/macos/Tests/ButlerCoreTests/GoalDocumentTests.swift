import ButlerCore
import Foundation
import Testing

private func section(_ id: String, _ text: String, _ provenance: Provenance = .modelEstimate) -> DocumentSection {
    DocumentSection(id: id, text: text, provenance: provenance)
}

@Suite("Goal document versioning")
struct DocumentVersioningTests {
    let bp: GoalBlueprint
    let brief: GoalBlueprint.DocumentSpec

    init() throws {
        bp = try GoalFixtures.blueprint()
        brief = try #require(bp.document("concept_brief"))
    }

    private func draft() throws -> GoalDocument {
        try DocumentVersioning.append(
            [section("objectives", "Grow"), section("summary", "A consultancy")],
            to: GoalDocument(goalID: "g", specID: "concept_brief"), spec: brief,
            capability: .draftSection, generation: 0, nowMs: 1
        ).get()
    }

    @Test("versions are appended in blueprint section order and never rewritten")
    func append() throws {
        let doc = try draft()
        #expect(doc.latest?.number == 1)
        #expect(doc.latest?.parent == nil)
        #expect(doc.latest?.sections.map(\.id) == ["summary", "objectives"])
        let edited = try DocumentVersioning.edit("summary", text: "A tech consultancy", in: doc, spec: brief,
                                                 generation: 0, nowMs: 2).get()
        #expect(edited.versions.count == 2)
        #expect(edited.version(1) == doc.latest, "earlier versions are immutable")
        #expect(edited.latest?.parent == 1)
        #expect(edited.latest?.section("summary")?.provenance == .userProvided)
        #expect(edited.latest?.section("objectives")?.provenance == .modelEstimate)
    }

    @Test("bad sections and no-op edits are refused")
    func refusals() throws {
        let doc = try draft()
        let empty = GoalDocument(goalID: "g", specID: "concept_brief")
        #expect(DocumentVersioning.append([section("pricing", "x")], to: empty, spec: brief,
                                          capability: .draftSection, generation: 0, nowMs: 1)
            == .failure(.unknownSection("pricing")))
        #expect(DocumentVersioning.append([section("summary", "   ")], to: empty, spec: brief,
                                          capability: .draftSection, generation: 0, nowMs: 1)
            == .failure(.emptySection("summary")))
        let long = String(repeating: "a", count: DocumentSection.maxTextLength + 1)
        #expect(DocumentVersioning.append([section("summary", long)], to: empty, spec: brief,
                                          capability: .draftSection, generation: 0, nowMs: 1)
            == .failure(.sectionTooLong("summary")))
        #expect(DocumentVersioning.edit("summary", text: "A consultancy", in: doc, spec: brief, generation: 0, nowMs: 2)
            .map(\.versions.count) == .success(2), "same text, new provenance, is a change")
        #expect(DocumentVersioning.confirm(["summary"], in: empty, spec: brief, generation: 0, nowMs: 2)
            == .failure(.noVersion))
        #expect(DocumentVersioning.confirm(["ghost"], in: doc, spec: brief, generation: 0, nowMs: 2)
            == .failure(.unknownSection("ghost")))
    }

    @Test("confirming keeps the text and marks it as the user's")
    func confirm() throws {
        let confirmed = try DocumentVersioning.confirm(["summary", "objectives"], in: try draft(), spec: brief,
                                                       generation: 0, nowMs: 3).get()
        #expect(confirmed.latest?.sections.allSatisfy { $0.provenance == .userProvided } == true)
        #expect(confirmed.latest?.sections.map(\.text) == ["A consultancy", "Grow"])
        #expect(DocumentVersioning.confirm(["summary"], in: confirmed, spec: brief, generation: 0, nowMs: 4)
            == .failure(.unchanged))
    }

    @Test("section diff lists added, changed, and removed sections")
    func diff() throws {
        let doc = try draft()
        let v2 = DocumentVersion(number: 2, parent: 1, createdAtMs: 2, generation: 0, capability: .userInput,
                                 sections: [section("summary", "Changed")])
        let changes = DocumentVersioning.diff(from: doc.latest, to: v2)
        #expect(changes.map(\.kind) == [.changed, .removed])
        #expect(changes.first?.before == "A consultancy" && changes.first?.after == "Changed")
        #expect(DocumentVersioning.diff(from: nil, to: v2).map(\.kind) == [.added])
    }

    @Test("changes are shown against the approved version, else the previous one")
    func comparisonBase() throws {
        var doc = try draft()
        #expect(DocumentVersioning.comparisonBase(doc) == nil, "a first draft has nothing to compare")
        doc = try DocumentVersioning.edit("summary", text: "v2", in: doc, spec: brief, generation: 0, nowMs: 2).get()
        #expect(DocumentVersioning.comparisonBase(doc)?.number == 1)
        doc.approvedVersion = 2
        #expect(DocumentVersioning.comparisonBase(doc)?.number == 1, "the approved latest compares with its parent")
        doc = try DocumentVersioning.edit("summary", text: "v3", in: doc, spec: brief, generation: 0, nowMs: 3).get()
        doc = try DocumentVersioning.edit("summary", text: "v4", in: doc, spec: brief, generation: 0, nowMs: 4).get()
        #expect(DocumentVersioning.comparisonBase(doc)?.number == 2, "newer work compares with what was approved")
    }

    @Test("pruning keeps the newest and the approved version")
    func pruning() throws {
        var doc = try draft()
        doc.approvedVersion = 1
        for n in 0..<(DocumentVersioning.maxVersions + 5) {
            doc = try DocumentVersioning.edit("summary", text: "Edit \(n)", in: doc, spec: brief,
                                              generation: 0, nowMs: Int64(n)).get()
        }
        #expect(doc.versions.count == DocumentVersioning.maxVersions)
        #expect(doc.version(1) != nil, "approved version survives")
        #expect(doc.latest?.section("summary")?.text == "Edit \(DocumentVersioning.maxVersions + 4)")
    }
}

@Suite("Goal document relationships and checks")
struct DocumentRelationshipTests {
    @Test("a pricing-style answer change flags the documents built from it (spec §8)")
    func answerImpact() throws {
        let bp = try GoalFixtures.blueprint()
        #expect(DocumentImpact.affectedDocuments(by: .answer("budget"), plan: nil, blueprint: bp) == ["financial_model"])
        #expect(DocumentImpact.affectedDocuments(by: .answer("structure"), plan: nil, blueprint: bp)
            == ["concept_brief", "registration_checklist", "financial_model"])
        let plan = GoalPlan(included: ["discovery", "financials", "review"], excluded: ["registration": .conditionNotMet])
        #expect(DocumentImpact.affectedDocuments(by: .answer("structure"), plan: plan, blueprint: bp)
            == ["concept_brief", "financial_model"], "excluded stages are not affected")
        #expect(DocumentImpact.preview(of: .answer("budget"), plan: plan, blueprint: bp)
            == "Changing Starting budget? may affect: Financial model")
    }

    @Test("reopening a stage affects only downstream documents")
    func stageImpact() throws {
        let bp = try GoalFixtures.blueprint()
        #expect(DocumentImpact.affectedDocuments(by: .stage("discovery"), plan: nil, blueprint: bp)
            == ["registration_checklist", "financial_model"])
        #expect(DocumentImpact.affectedDocuments(by: .document("financial_model"), plan: nil, blueprint: bp).isEmpty)
        #expect(DocumentImpact.preview(of: .stage("review"), plan: nil, blueprint: bp) == nil)
    }

    @Test("approval needs every section present and confirmed")
    func approvalIssues() throws {
        let bp = try GoalFixtures.blueprint()
        let spec = try #require(bp.document("concept_brief"))
        #expect(DocumentChecks.approvalIssues(for: "discovery", documents: [:], blueprint: bp)
            == [.missingDocument(document: "concept_brief")])
        let partial = try DocumentVersioning.append([section("summary", "S", .userProvided)],
                                                    to: GoalDocument(goalID: "g", specID: "concept_brief"), spec: spec,
                                                    capability: .userInput, generation: 0, nowMs: 1).get()
        #expect(DocumentChecks.approvalIssues(for: "discovery", documents: ["concept_brief": partial], blueprint: bp)
            == [.missingSection(document: "concept_brief", section: "objectives")])
        let drafted = try DocumentVersioning.append([section("summary", "S", .userProvided), section("objectives", "O")],
                                                    to: partial, spec: spec, capability: .draftSection,
                                                    generation: 0, nowMs: 2).get()
        #expect(DocumentChecks.approvalIssues(for: "discovery", documents: ["concept_brief": drafted], blueprint: bp)
            == [.unconfirmedSection(document: "concept_brief", section: "objectives")])
        #expect(DocumentChecks.approvalIssues(for: "review", documents: [:], blueprint: bp).isEmpty)
    }

    @Test("labelled figures that disagree across documents are warnings")
    func figureMismatch() {
        func doc(_ id: String, _ text: String) -> GoalDocument {
            GoalDocument(goalID: "g", specID: id, versions: [DocumentVersion(
                number: 1, parent: nil, createdAtMs: 0, generation: 0, capability: .userInput,
                sections: [section("body", text, .userProvided)])])
        }
        let issues = DocumentChecks.figureMismatches(in: [
            "portfolio": doc("portfolio", "Hourly rate: $150\n- Day rate: 1,200"),
            "model": doc("model", "* hourly rate: 200 per hour\nDay rate: $1200.00")
        ])
        // Labels match case-insensitively and keep the first spelling seen (documents in id order);
        // "1,200" and "$1200.00" are the same figure.
        #expect(issues == [.figureMismatch(label: "hourly rate", documents: ["model", "portfolio"],
                                           values: ["200", "150"])])
        #expect(issues.allSatisfy { !$0.isBlocking })
        #expect(DocumentChecks.figureMismatches(in: ["only": doc("only", "Rate: 1\nRate: 2")]).isEmpty)
    }

    @Test("document status follows the producing stage")
    func status() throws {
        var d = try GoalDriver()
        d.answerFull()
        d.must(.proposePlan)
        d.must(.approvePlan)
        func status(_ id: String) -> DocumentStatus {
            GoalDocument.status(of: id, documents: [:], goal: d.goal, blueprint: d.blueprint)
        }
        #expect(status("concept_brief") == .notStarted)
        #expect(status("registration_checklist") == .notInPlan)
        d.finish("discovery")
        #expect(status("concept_brief") == .approved)
        d.must(.answer(questionID: "business_idea", text: "Bakery", provenance: .userProvided))
        #expect(status("concept_brief") == .mayNeedUpdating)
    }

    @Test("markdown export carries provenance, answers, and the professional-advice note")
    func export() throws {
        var d = try GoalDriver()
        d.answerFull()
        let spec = try #require(d.blueprint.document("financial_model"))
        let doc = try DocumentVersioning.append(
            [section("assumptions", "Rate: 150", .userProvided), section("forecast", "Grows", .recommendation)],
            to: GoalDocument(goalID: "g1", specID: "financial_model"), spec: spec,
            capability: .templateFill, generation: 0, nowMs: 1).get()
        let md = try #require(DocumentExport.markdown(documentID: "financial_model", documents: ["financial_model": doc],
                                                      goal: d.goal, blueprint: d.blueprint))
        #expect(md.hasPrefix("# Financial model"))
        #expect(md.contains("## Forecast\n\nGrows\n\n> Recommendation"))
        #expect(md.contains("**How will it operate?** Sole trader _(You told Butler)_"))
        #expect(md.contains("qualified professional"))
        #expect(DocumentExport.markdown(documentID: "concept_brief", documents: [:], goal: d.goal, blueprint: d.blueprint) == nil)
    }
}
