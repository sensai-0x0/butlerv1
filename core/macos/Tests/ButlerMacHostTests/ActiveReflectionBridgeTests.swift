import ButlerCore
@testable import ButlerMacHostKit
import Foundation
import Testing

private actor ReflectionRequestRecorder {
    var draftId: String??
    func record(_ id: String?) { draftId = .some(id) }
}

@Suite("Active Reflection bridge")
struct ActiveReflectionBridgeTests {
    @Test("Chrome explicitly opens the Mac editor and receives a correlated acknowledgement")
    func opensEditor() async throws {
        let server = BridgeServerActor(controller: Controller(clock: SystemClock()), consentStore: FakeConsentStore())
        let recorder = ReflectionRequestRecorder()
        await server.setUIEventHandler { event in
            if case let .activeReflectionRequested(draftId) = event { await recorder.record(draftId) }
        }
        let request = makeEnvelope(.activeReflectionOpen, msgId: "reflect_1", payload: ["draftId": .string("draft_1")])
        let ack = try #require(await server.handleEnvelope(request))
        #expect(ack.type == .activeReflectionAck)
        #expect(ack.inReplyTo == "reflect_1")
        #expect(ack.payload["status"] == .string("opened"))
        #expect(await recorder.draftId == .some("draft_1"))
    }

    @Test("A missing UI handler fails closed and non-Chrome clients cannot open the editor")
    func unavailableAndWrongSource() async throws {
        let server = BridgeServerActor(controller: Controller(clock: SystemClock()), consentStore: FakeConsentStore())
        let ack = try #require(await server.handleEnvelope(makeEnvelope(.activeReflectionOpen)))
        #expect(ack.payload["status"] == .string("unavailable"))
        var wrongSource = makeEnvelope(.activeReflectionOpen)
        wrongSource.sourceClient = .macos
        #expect(await server.handleEnvelope(wrongSource) == nil)
    }

    @Test("Workflow saved summaries are bounded and strictly decoded")
    func workflowSavedValidation() throws {
        let valid = Data(#"{"workflowId":"wf_1","name":"Precise flow","version":2}"#.utf8)
        #expect(try JSONDecoder().decode(WorkflowSavedPayload.self, from: valid).version == 2)
        let extra = Data(#"{"workflowId":"wf_1","name":"Precise flow","version":2,"steps":[]}"#.utf8)
        #expect(throws: Error.self) { _ = try JSONDecoder().decode(WorkflowSavedPayload.self, from: extra) }
    }
}
