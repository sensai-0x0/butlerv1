import ButlerCore
@testable import ButlerIntelligenceHost
import Foundation
import Testing

/// In-memory stand-ins for the Keychain, consent marker, and audit store.
actor FakeSecretStore: RuntimeSecretStore {
    var values: [String: String]
    var failing = false
    private(set) var reads: [String] = []

    init(_ values: [String: String] = [:]) { self.values = values }

    func runtimeSecret(account: String) async throws -> String? {
        reads.append(account)
        if failing { throw CocoaError(.fileReadNoPermission) }
        return values[account]
    }

    func setFailing(_ value: Bool) { failing = value }
}

actor FakeConsent: CloudInferenceConsentStore {
    var state: CloudInferenceConsentState
    init(_ enabled: Bool) { state = CloudInferenceConsentState(enabled: enabled, generation: 1) }
    func cloudInferenceConsent() async -> CloudInferenceConsentState { state }
    func set(_ enabled: Bool) { state = CloudInferenceConsentState(enabled: enabled, generation: state.generation + 1) }
}

actor RecordingAudit: RuntimeAuditSink {
    private(set) var entries: [(String, String)] = []
    func record(eventType: String, summary: String) async { entries.append((eventType, summary)) }
    func summaries() -> [String] { entries.map(\.1) }
}

private let placeholder = "placeholder-not-a-real-credential"
private let anthropicAccount = "butler.provider.anthropic.key"

private func code(of error: Error) -> RuntimeErrorCode? {
    if case RuntimeHostError.runtime(let payload) = error { return payload.code }
    return nil
}

@Suite struct CredentialBrokerTests {
    func broker(consent: Bool = true, tracing: Bool = false, store: FakeSecretStore? = nil, audit: RecordingAudit? = nil)
        -> (CredentialBroker, FakeSecretStore, FakeConsent, RecordingAudit) {
        let store = store ?? FakeSecretStore([anthropicAccount: placeholder, "butler.dev.langsmith.key": placeholder])
        let consentStore = FakeConsent(consent)
        let audit = audit ?? RecordingAudit()
        return (CredentialBroker(activeProvider: "anthropic", devTracingEnabled: tracing, store: store,
                                 consent: consentStore, audit: audit), store, consentStore, audit)
    }

    @Test func grantsActiveProviderWhileConsentIsOn() async throws {
        let (broker, store, _, audit) = broker()
        let result = try await broker.credentials(params: ["provider": .string("anthropic")])
        #expect(result == ["provider": .string("anthropic"), "secret": .string(placeholder)])
        #expect(await store.reads == [anthropicAccount])
        let summaries = await audit.summaries()
        #expect(summaries == ["provider=anthropic outcome=granted"])
        #expect(!summaries.joined().contains(placeholder))
    }

    @Test func refusesWhenConsentIsOffWithoutTouchingTheKeychain() async throws {
        let (broker, store, _, audit) = broker(consent: false)
        await #expect(throws: RuntimeHostError.self) { try await broker.credentials(params: ["provider": .string("anthropic")]) }
        do { _ = try await broker.credentials(params: ["provider": .string("anthropic")]) } catch { #expect(code(of: error) == .policyDenied) }
        #expect(await store.reads.isEmpty)
        #expect(await audit.summaries().allSatisfy { $0 == "provider=anthropic outcome=denied" })
    }

    @Test func revokingConsentBlocksTheNextRequest() async throws {
        let (broker, _, consent, _) = broker()
        _ = try await broker.credentials(params: ["provider": .string("anthropic")])
        await consent.set(false)
        do {
            _ = try await broker.credentials(params: ["provider": .string("anthropic")])
            Issue.record("expected a refusal after revocation")
        } catch { #expect(code(of: error) == .policyDenied) }
    }

    @Test(arguments: [["provider": JSONValue.string("openai")], ["provider": .string("../etc")], [:],
                      ["provider": .string("anthropic"), "extra": .bool(true)], ["provider": .int(3)]])
    func refusesOtherProvidersAndMalformedRequests(params: [String: JSONValue]) async throws {
        let (broker, store, _, _) = broker()
        do {
            _ = try await broker.credentials(params: params)
            Issue.record("expected a refusal")
        } catch {
            #expect([RuntimeErrorCode.policyDenied, .invalidRequest].contains(code(of: error)))
        }
        #expect(await store.reads.isEmpty)
    }

    @Test func tracingKeyNeedsDevTracingAtLaunchAndCloudConsent() async throws {
        let (off, _, _, _) = broker(tracing: false)
        do { _ = try await off.credentials(params: ["provider": .string("langsmith")]); Issue.record("expected refusal") }
        catch { #expect(code(of: error) == .policyDenied) }
        let (noConsent, noConsentStore, _, _) = broker(consent: false, tracing: true)
        do { _ = try await noConsent.credentials(params: ["provider": .string("langsmith")]); Issue.record("expected refusal") }
        catch { #expect(code(of: error) == .policyDenied) }
        #expect(await noConsentStore.reads.isEmpty)
        let (on, store, _, _) = broker(consent: true, tracing: true)
        let result = try await on.credentials(params: ["provider": .string("langsmith")])
        #expect(result["secret"] == .string(placeholder))
        #expect(await store.reads == ["butler.dev.langsmith.key"])
    }

    @Test func missingKeyAndKeychainErrorsAreProviderAuth() async throws {
        let empty = FakeSecretStore([:])
        let (broker, _, _, audit) = broker(store: empty)
        do { _ = try await broker.credentials(params: ["provider": .string("anthropic")]); Issue.record("expected refusal") }
        catch { #expect(code(of: error) == .providerAuth) }
        await empty.setFailing(true)
        do { _ = try await broker.credentials(params: ["provider": .string("anthropic")]); Issue.record("expected refusal") }
        catch { #expect(code(of: error) == .providerAuth) }
        #expect(await audit.summaries() == ["provider=anthropic outcome=missing", "provider=anthropic outcome=keychain_error"])
    }

    @Test func accountNamesMatchTheDeveloperCLI() {
        #expect(RuntimeCredentialAccount.account(for: "anthropic") == "butler.provider.anthropic.key")
        #expect(RuntimeCredentialAccount.account(for: "langsmith") == "butler.dev.langsmith.key")
        #expect(RuntimeCredentialAccount.account(for: "Bad Name") == nil)
        #expect(RuntimeCredentialAccount.service == "com.metacogna.butler")
    }
}

@Suite struct PermissionBrokerTests {
    @Test func offersRegistryToolsOnlyWithConsentAndNeverHumanOnlyOnes() async throws {
        let registry = ToolRegistry()
        let consent = FakeConsent(true)
        let broker = PermissionBroker(registry: registry, consent: consent)
        let tools = await broker.proposableTools()
        #expect(!tools.isEmpty)
        #expect(tools.map(\.name) == tools.map(\.name).sorted())
        #expect(!tools.contains { PermissionBroker.neverProposable.contains($0.name) })
        #expect(!tools.contains { name in PermissionBroker.forbiddenPrefixes.contains { name.name.hasPrefix($0) } })
        #expect(await broker.mayPropose(tools[0].name))
        #expect(await !broker.mayPropose("memory.promote"))
        await consent.set(false)
        #expect(await broker.proposableTools().isEmpty)
    }
}

@Suite struct RuntimeHostRouterTests {
    @Test func routesCredentialsAndDeniesEverythingElse() async throws {
        let broker = CredentialBroker(activeProvider: "anthropic", store: FakeSecretStore([anthropicAccount: placeholder]),
                                      consent: FakeConsent(true))
        let router = RuntimeHostRouter(credentials: broker)
        let result = try await router.handle(method: .credentialsGet, params: ["provider": .string("anthropic")])
        #expect(result["provider"] == .string("anthropic"))
        for method in [RuntimeMethod.memorySearch, .toolPropose] {
            do { _ = try await router.handle(method: method, params: [:]); Issue.record("expected refusal") }
            catch { #expect(code(of: error) == .policyDenied) }
        }
    }

    @Test func revocationCancelsInFlightRuntimeWork() async throws {
        var slow = ScriptedRuntime.Script()
        slow.streamWords = (0..<100).map { "w\($0)" }
        slow.eventDelay = .milliseconds(20)
        let launcher = FakeLauncher(scripts: [slow])
        let supervisor = RuntimeSupervisor(configuration: testConfiguration, launcher: launcher)
        try await supervisor.start()
        let connection = try await supervisor.activeConnection()
        let result = Task { await collect(await connection.stream(sampleRequest, timeout: .seconds(5))) }
        try await Task.sleep(for: .milliseconds(50))
        let revocation = CloudInferenceRevocation(supervisor: supervisor)
        await revocation.consentChanged(to: CloudInferenceConsentState(enabled: true, generation: 2))  // no-op
        await revocation.consentChanged(to: CloudInferenceConsentState(enabled: false, generation: 3))
        let (_, error) = await result.value
        #expect(error as? RuntimeHostError == .staleGeneration)
        #expect(await eventually { await launcher.last!.runtime.cancelTargets().count == 1 })
    }
}
