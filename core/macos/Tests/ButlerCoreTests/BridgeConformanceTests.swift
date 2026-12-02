import ButlerCore
import Foundation
import Testing

/// Conformance against shared/bridge. The TypeScript twin is
/// core/chrome/workflow-mirror/src/contracts/bridge.conformance.test.ts; both read the same
/// fixtures, so Chrome and the Mac cannot disagree about what a valid message is.
@Suite("butler-bridge conformance (shared/bridge)")
struct BridgeConformanceTests {
    private static let bridgeDir = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // ButlerCoreTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // macos
        .deletingLastPathComponent()  // core
        .deletingLastPathComponent()  // repo root
        .appendingPathComponent("shared/bridge")

    private struct Fixture: Decodable {
        let description: String
        let envelope: [String: JSONValue]
    }

    private struct Catalogue: Decodable {
        struct Message: Decodable { let type: String }
        let messages: [Message]
    }

    private static func fixtureNames(_ kind: String) -> [String] {
        let dir = bridgeDir.appendingPathComponent("fixtures/\(kind)")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.filter { $0.hasSuffix(".json") }.sorted()
    }

    private static func load(_ kind: String, _ name: String) throws -> Fixture {
        let url = bridgeDir.appendingPathComponent("fixtures/\(kind)/\(name)")
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    /// What the Mac accepts: a version-1 envelope whose payload passes its typed, strict decoder.
    private static func macAccepts(_ raw: [String: JSONValue]) -> Bool {
        guard let data = try? JSONEncoder().encode(raw),
              let envelope = try? JSONDecoder().decode(BridgeEnvelope.self, from: data),
              envelope.protocolVersion == 1 else { return false }
        do {
            switch envelope.type {
            case .helloAck, .consentUpdate:
                _ = try BridgePayloadCodec.decode(ConsentPayload.self, from: envelope.payload).validated()
            case .activitySync:
                _ = try BridgePayloadCodec.decode(ChromeActivity.self, from: envelope.payload).validated()
            case .workflowSaved:
                _ = try BridgePayloadCodec.decode(ChromeSavedWorkflow.self, from: envelope.payload).validated()
            case .workflowAck:
                _ = try BridgePayloadCodec.decode(WorkflowAckPayload.self, from: envelope.payload).validated()
            default:
                break  // untyped legacy messages; see shared/bridge/README.md
            }
            return true
        } catch {
            return false
        }
    }

    @Test("Swift MessageType lists exactly the catalogue's types")
    func catalogueMatches() throws {
        let data = try Data(contentsOf: Self.bridgeDir.appendingPathComponent("messages.json"))
        let catalogue = try JSONDecoder().decode(Catalogue.self, from: data)
        let swiftTypes = Set(BridgeEnvelope.MessageType.allCases.map(\.rawValue))
        #expect(swiftTypes == Set(catalogue.messages.map(\.type)))
    }

    @Test("fixtures are present")
    func fixturesPresent() {
        #expect(Self.fixtureNames("valid").count >= 5)
        #expect(Self.fixtureNames("invalid").count >= 5)
    }

    @Test("every valid fixture is accepted", arguments: fixtureNames("valid"))
    func validAccepted(name: String) throws {
        let fixture = try Self.load("valid", name)
        #expect(Self.macAccepts(fixture.envelope), "\(name): \(fixture.description)")
    }

    @Test("every invalid fixture is rejected", arguments: fixtureNames("invalid"))
    func invalidRejected(name: String) throws {
        let fixture = try Self.load("invalid", name)
        #expect(!Self.macAccepts(fixture.envelope), "\(name): \(fixture.description)")
    }
}
