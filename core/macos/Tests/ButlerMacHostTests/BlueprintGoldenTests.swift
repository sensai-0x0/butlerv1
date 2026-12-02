import ButlerCore
@testable import ButlerMacHostKit
import Foundation
import Testing

private struct ScriptedModel: GoalModelPort {
    func isAvailable() async -> Bool { true }
    func generate(instructions: String, prompt: String) async throws -> String {
        let section = prompt.split(separator: "\n").first { $0.hasPrefix("Section: ") }.map(String.init) ?? "Section"
        return "Draft. \(section.dropFirst("Section: ".count)). To confirm: details with the user."
    }
}

/// Golden runs (guided-goals G8.2.1): each bundled blueprint driven to completion with scripted
/// answers and deterministic adapters, then an upstream change that must ripple downstream.
@Suite("Bundled blueprint golden runs")
struct BlueprintGoldenTests {
    private func coordinator() -> GoalCoordinator {
        let model = ScriptedModel()
        let router = CapabilityRouter(adapters: [
            ModelDraftAdapter(capability: .draftSection, model: model),
            ModelDraftAdapter(capability: .summariseSources, model: model),
            TemplateFillAdapter(), ChecklistAdapter(), ReconcileAdapter()
        ])
        return GoalCoordinator(repository: InMemoryGoalRepository(),
                               registry: BlueprintRegistry(source: BundleBlueprintSource()),
                               router: router, now: { 1 }, makeID: { "golden" })
    }

    private func answer(for question: GoalBlueprint.Question) -> String {
        switch question.kind {
        case .choice: question.choices?.first ?? "x"
        case .number: "5"
        case .currency: "10000"
        case .date: "2027-06-30"
        case .text, .longText: "Golden answer for \(question.id)"
        }
    }

    private func drive(_ blueprintID: String) async throws -> (GoalCoordinator, GoalWorkspace) {
        let c = coordinator()
        var ws = try await c.startGoal(blueprintID: blueprintID, title: "Golden \(blueprintID)").get()
        for question in ws.blueprint.discovery {
            ws = try await c.apply(.answer(questionID: question.id, text: answer(for: question), provenance: .userProvided),
                                   goalID: "golden").get()
        }
        ws = try await c.apply(.proposePlan, goalID: "golden").get()
        ws = try await c.apply(.approvePlan, goalID: "golden").get()
        let order = try StageGraph(ws.blueprint.stages).topologicalOrder.filter { ws.goal.plan?.included.contains($0) == true }
        for stageID in order {
            let stage = try #require(ws.blueprint.stage(stageID))
            ws = try await c.apply(.startStage(stageID), goalID: "golden").get()
            for task in stage.tasks where task.capability != .userInput && task.capability != .questionnaire {
                ws = try await c.runTask(goalID: "golden", stageID: stageID, taskID: task.id).get().0
            }
            for docID in stage.outputs {
                let unconfirmed = Set(ws.documents[docID]?.latest?.sections.map(\.id) ?? [])
                let spec = try #require(ws.blueprint.document(docID))
                for missing in spec.sections where !unconfirmed.contains(missing.id) {
                    ws = try await c.editDocument(goalID: "golden", documentID: docID, sectionIDs: [missing.id],
                                                  text: "Written by the user").get()
                }
                if !unconfirmed.isEmpty {
                    ws = try await c.editDocument(goalID: "golden", documentID: docID, sectionIDs: unconfirmed, text: nil).get()
                }
            }
            let started = try #require(ws.goal.stages[stageID]?.startedAtGeneration)
            ws = try await c.apply(.submitForReview(stageID, generation: started), goalID: "golden").get()
            ws = try await c.apply(.approveStage(stageID, acknowledgedProfessionalReview: true), goalID: "golden").get()
        }
        return (c, ws)
    }

    @Test("each blueprint runs to completion with every planned document approved",
          arguments: ["establish-business", "project-launch", "learning-programme"])
    func completes(blueprintID: String) async throws {
        let (_, ws) = try await drive(blueprintID)
        #expect(ws.goal.phase == .completed)
        #expect(ws.decisions.isEmpty)
        for stageID in ws.goal.plan?.included ?? [] {
            for docID in ws.blueprint.stage(stageID)?.outputs ?? [] {
                #expect(ws.documentStatus(docID) == .approved, "\(blueprintID): \(docID)")
                #expect(ws.documents[docID]?.approvedVersion == ws.documents[docID]?.latest?.number)
            }
        }
        let collection = DocumentExport.collection(documents: ws.documents, goal: ws.goal, blueprint: ws.blueprint)
        #expect(collection.contains("# "))
    }

    @Test("changing an early answer marks dependent approved work as needing an update",
          arguments: ["establish-business", "project-launch", "learning-programme"])
    func ripple(blueprintID: String) async throws {
        let (c, ws) = try await drive(blueprintID)
        let first = try #require(ws.blueprint.stages.first)
        let read = try #require(first.tasks.flatMap(\.inputs).compactMap { input -> String? in
            if case let .answer(id) = input { return id } else { return nil }
        }.first)
        let impacted = DocumentImpact.affectedDocuments(by: .answer(read), plan: ws.goal.plan, blueprint: ws.blueprint)
        let after = try await c.apply(.answer(questionID: read, text: "A changed answer", provenance: .userProvided),
                                      goalID: "golden").get()
        #expect(after.goal.phase != .completed)
        #expect(!impacted.isEmpty)
        for docID in impacted {
            #expect(after.documentStatus(docID) == .mayNeedUpdating, "\(blueprintID): \(docID)")
        }
    }
}
