import ButlerCore
@testable import ButlerIntelligenceHost
import CryptoKit
import Foundation
import Testing

/// Swift ↔ Python parity for the Supervisor contracts (S1): shared fixtures, canonical hashing, signing payloads.
@Suite struct SupervisorContractTests {
    static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("shared/schemas/fixtures/supervisor")

    static func files(_ schema: String, _ kind: String) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: fixtures.appendingPathComponent("\(schema)/\(kind)"),
                                                    includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func object(_ data: Data) throws -> NSDictionary {
        try #require(try JSONSerialization.jsonObject(with: data) as? NSDictionary)
    }

    @Test func everyEventFixtureDecodesWithAValidHashAndRoundTrips() throws {
        let files = try Self.files("SupervisorEvent", "valid")
        #expect(files.count == 10)
        for file in files {
            let raw = try Data(contentsOf: file)
            let event = try SupervisorCanonical.decoder().decode(SupervisorEvent.self, from: raw)
            #expect(event.hashIsValid, "\(file.lastPathComponent): Swift canonical payload hash differs from Python")
            let reencoded = try SupervisorCanonical.encoder().encode(event)
            #expect(try Self.object(reencoded) == Self.object(raw), "\(file.lastPathComponent)")
        }
    }

    @Test func swiftBuiltEventsCarryTheCanonicalHash() throws {
        let payload = GoalDecidedPayload(decision: "approved", stepCount: 4)
        let event = try SupervisorEvent(occurredAt: Date(timeIntervalSince1970: 0.25), workspaceId: "ws-local",
                                        correlationId: "corr-1", objects: [.init(.goal, "goal-1")],
                                        payload: .goalDecided(payload))
        #expect(event.hashIsValid && event.occurredAt == "1970-01-01T00:00:00.250Z")
        #expect(event.objects == [.init(.goal, "goal-1")])
        let json = String(decoding: try SupervisorCanonical.encoder().encode(payload), as: UTF8.self)
        #expect(json == #"{"decision":"approved","step_count":4}"#)
    }

    @Test func tamperedPayloadFailsTheHash() throws {
        let raw = try Data(contentsOf: Self.files("SupervisorEvent", "valid").first { $0.lastPathComponent == "model_call.json" }!)
        var event = try SupervisorCanonical.decoder().decode(SupervisorEvent.self, from: raw)
        guard case .modelCall(var payload) = event.payload else { Issue.record("expected model.call"); return }
        payload.latencyMs += 1
        event.payload = .modelCall(payload)
        #expect(!event.hashIsValid)
    }

    @Test func approvalSigningPayloadMatchesPython() throws {
        let raw = try Data(contentsOf: Self.fixtures.appendingPathComponent("ApprovalDecision/valid/example.json"))
        let approval = try SupervisorCanonical.decoder().decode(SupervisorApprovalDecision.self, from: raw)
        let digest = SHA256.hash(data: try approval.signingPayload()).map { String(format: "%02x", $0) }.joined()
        // sha256 of butler_supervisor ApprovalDecision.signing_payload() for the same fixture.
        #expect(digest == "7481f3f82b8718f2395181ef4147dfc1ecb91f0753b900e12abc8dab522b68c2")
    }

    @Test func deploymentFixturesDecode() throws {
        for file in try Self.files("DeploymentRecord", "valid") {
            let record = try SupervisorCanonical.decoder().decode(SupervisorDeploymentRecord.self, from: Data(contentsOf: file))
            #expect(record.deployedBy == "butler_app")
        }
    }

    @Test func protocolFixturesFailClosed() throws {
        for file in try Self.files("SupervisorProtocol", "valid") {
            let envelope = try SupervisorCanonical.decoder().decode(SupervisorEnvelope.self, from: Data(contentsOf: file))
            #expect(envelope.isWellFormed, "\(file.lastPathComponent)")
        }
        for file in try Self.files("SupervisorProtocol", "invalid") {
            let envelope = try? SupervisorCanonical.decoder().decode(SupervisorEnvelope.self, from: Data(contentsOf: file))
            #expect(envelope?.isWellFormed != true, "\(file.lastPathComponent) should be rejected")
        }
        #expect(!SupervisorEnvelope.methods.contains { $0.contains("approve") || $0.contains("promote") })
    }
}
