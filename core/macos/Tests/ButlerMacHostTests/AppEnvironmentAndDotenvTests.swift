@testable import ButlerMacHostKit
import ButlerIntelligenceHost
import Foundation
import Testing

private actor DotenvTestConsent: CloudInferenceConsentStore {
    var state: CloudInferenceConsentState
    init(_ enabled: Bool) { state = CloudInferenceConsentState(enabled: enabled, generation: 1) }
    func cloudInferenceConsent() async -> CloudInferenceConsentState { state }
    func set(_ enabled: Bool) { state = CloudInferenceConsentState(enabled: enabled, generation: state.generation + 1) }
}

@Suite struct AppEnvironmentAndDotenvTests {
    // MARK: - Environment selection

    @Test func debugBuildsDefaultToDevelopment() {
        #if DEBUG
        #expect(AppEnvironment.resolve(environment: [:]) == .development)
        #expect(AppEnvironment.resolve(environment: ["BUTLER_ENV": "staging"]) == .staging)
        #expect(AppEnvironment.resolve(environment: ["BUTLER_ENV": "production"]) == .production)
        #else
        #expect(AppEnvironment.resolve(environment: ["BUTLER_ENV": "development"]) == .production)
        #endif
    }

    @Test func unknownEnvironmentFailsClosedToProduction() {
        #expect(AppEnvironment.resolve(environment: ["BUTLER_ENV": "stagin"]) == .production)
        #expect(AppEnvironment.resolve(environment: ["BUTLER_ENV": ""]) == .production)
    }

    @Test func environmentsUseSeparateKeychainNamespacesAndDataDirectories() {
        #expect(AppEnvironment.production.keychainService == "com.metacogna.butler")
        #expect(Set(AppEnvironment.allCases.map(\.keychainService)).count == AppEnvironment.allCases.count)
        #expect(Set(AppEnvironment.allCases.map(\.applicationSupportDirectoryName)).count == AppEnvironment.allCases.count)
        #expect(AppEnvironment.development.usesDotenvCredentials)
        #expect(!AppEnvironment.staging.usesDotenvCredentials)
        #expect(!AppEnvironment.production.usesDotenvCredentials)
    }

    // MARK: - Dotenv parsing and credential routing

    @Test func parsesDotenvSyntaxWithoutShellExpansion() throws {
        let values = try DotenvCredentialStore.parse("""
        # comment
        ANTHROPIC_API_KEY=alpha
        export GEMINI_API_KEY="beta gamma"
        LANGSMITH_API_KEY='delta#epsilon'
        LANGSMITH_PROJECT=butler-runtime-dev
        LANGSMITH_INCLUDE_CONTENT=true
        EMPTY=
        """)
        #expect(values["ANTHROPIC_API_KEY"] == "alpha")
        #expect(values["GEMINI_API_KEY"] == "beta gamma")
        #expect(values["LANGSMITH_API_KEY"] == "delta#epsilon")
        #expect(values["EMPTY"] == "")
    }

    @Test func rejectsMalformedLinesAndOversizedFiles() throws {
        #expect(throws: DotenvCredentialStore.LoadError.invalidLine(2)) {
            try DotenvCredentialStore.parse("GOOD=1\nnot a declaration")
        }
        #expect(throws: DotenvCredentialStore.LoadError.invalidLine(1)) {
            try DotenvCredentialStore.parse("1BAD=value")
        }

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("butler-dotenv-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(count: 1_048_577).write(to: url)
        #expect(throws: DotenvCredentialStore.LoadError.fileTooLarge) {
            try DotenvCredentialStore.parseFile(url)
        }
    }

    @Test func servesOnlyKnownProviderAccounts() async throws {
        let store = DotenvCredentialStore(values: [
            "ANTHROPIC_API_KEY": "",
            "CLAUDE_API_KEY": "alpha",
            "GEMINI_API_KEY": "gamma",
            "LANGSMITH_API_KEY": "",
            "LANGSMITH_TRACING_KEY": "trace",
            "UNRELATED_SECRET": "never",
        ])
        #expect(await store.hasProviderSecret(provider: "anthropic"))
        #expect(!(await store.hasProviderSecret(provider: "openai")))
        #expect(try await store.providerSecret(provider: "anthropic") == "alpha")
        #expect(try await store.providerSecret(provider: "gemini") == "gamma")
        #expect(try await store.providerSecret(provider: "langsmith") == "trace")
        #expect(try await store.runtimeSecret(account: "butler.provider.anthropic.key") == "alpha")
        #expect(try await store.runtimeSecret(account: "butler.dev.langsmith.key") == "trace")
        #expect(try await store.runtimeSecret(account: "butler.store.aes256") == nil)
    }

    @Test func laterFilesOverrideEarlierFiles() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("butler-dotenv-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let base = directory.appendingPathComponent(".env")
        let development = directory.appendingPathComponent(".env.development")
        try "ANTHROPIC_API_KEY=base\nGEMINI_API_KEY=base-gemini\n".write(to: base, atomically: true, encoding: .utf8)
        try "ANTHROPIC_API_KEY=development\n".write(to: development, atomically: true, encoding: .utf8)

        let store = try DotenvCredentialStore.load(files: [base, development])
        #expect(try await store.providerSecret(provider: "anthropic") == "development")
        #expect(try await store.providerSecret(provider: "gemini") == "base-gemini")
    }

    @Test func explicitFileOverrideReadsOnlyThatFile() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("butler-dotenv-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("custom.env")
        try "ANTHROPIC_API_KEY=custom\n".write(to: file, atomically: true, encoding: .utf8)

        let store = try DotenvCredentialStore.loadDevelopment(
            environment: [DotenvCredentialStore.fileOverrideKey: file.path],
            currentDirectory: directory
        )
        #expect(try await store.providerSecret(provider: "anthropic") == "custom")
        #expect(try await store.providerSecret(provider: "gemini") == nil)
    }

    @Test func brokerServesDotenvKeysOnlyWhileConsentIsOn() async throws {
        let store = DotenvCredentialStore(values: [
            "CLAUDE_API_KEY": "alpha",
            "LANGSMITH_TRACING_KEY": "trace",
        ])
        let consent = DotenvTestConsent(true)
        let broker = CredentialBroker(activeProviders: ["anthropic"], devTracingEnabled: true,
                                      store: store, consent: consent)
        let anthropic = try await broker.credentials(params: ["provider": .string("anthropic")])
        let tracing = try await broker.credentials(params: ["provider": .string("langsmith")])
        #expect(anthropic["secret"] == .string("alpha"))
        #expect(tracing["secret"] == .string("trace"))

        await consent.set(false)
        do {
            _ = try await broker.credentials(params: ["provider": .string("anthropic")])
            Issue.record("expected a refusal after consent is revoked")
        } catch {
            if case RuntimeHostError.runtime(let payload) = error {
                #expect(payload.code == .policyDenied)
            } else {
                Issue.record("unexpected error: \(error)")
            }
        }
    }

    @Test func tracingOptionsComeFromTheSameDotenvAndRequireHTTPS() {
        let enabled = DotenvCredentialStore(values: [
            "LANGSMITH_API_KEY": "trace",
            "LANGSMITH_PROJECT": "butler-runtime-dev",
            "LANGSMITH_ENDPOINT": "https://api.smith.langchain.com",
            "LANGSMITH_WORKSPACE_ID": "6f9619ff-8b86-d011-b42d-00c04fc964ff",
            "LANGSMITH_INCLUDE_CONTENT": "true",
        ]).tracingOptions
        #expect(enabled?.project == "butler-runtime-dev")
        #expect(enabled?.endpoint?.absoluteString == "https://api.smith.langchain.com")
        #expect(enabled?.workspaceID?.uuidString.lowercased() == "6f9619ff-8b86-d011-b42d-00c04fc964ff")
        #expect(enabled?.includeContent == true)

        let defaults = DotenvCredentialStore(values: [
            "LANGSMITH_API_KEY": "",
            "LANGSMITH_TRACING_KEY": "trace",
        ]).tracingOptions
        #expect(defaults?.project == "butler-runtime-dev")
        #expect(defaults?.includeContent == false)

        #expect(DotenvCredentialStore(values: [:]).tracingOptions == nil)
        #expect(DotenvCredentialStore(values: ["LANGSMITH_PROJECT": "p"]).tracingOptions == nil)
        #expect(DotenvCredentialStore(values: ["LANGSMITH_API_KEY": "trace",
                                              "LANGSMITH_ENDPOINT": "http://insecure.example"]).tracingOptions == nil)
        #expect(DotenvCredentialStore(values: ["LANGSMITH_API_KEY": "trace",
                                              "LANGSMITH_ENDPOINT": "https://example.com/?q=1"]).tracingOptions == nil)
    }

    // MARK: - Layered config (config/*.yaml → AppConfig+Environments.generated.swift)

    @Test func environmentsDelegateToGeneratedConfig() {
        for environment in AppEnvironment.allCases {
            #expect(environment.config.environment == environment.rawValue)
            #expect(environment.keychainService == environment.config.keychainService)
            #expect(environment.applicationSupportDirectoryName == environment.config.appSupportDirectoryName)
        }
        #expect(AppEnvironment.production.config.credentialSource == .keychain)
        #expect(AppEnvironment.production.config.langSmith.enabled == false)
        #expect(AppEnvironment.development.config.runtimeLogLevel == .debug)
    }

    @Test func configuredKeychainAccountsMatchTheRuntimeBroker() {
        for environment in AppEnvironment.allCases {
            for provider in environment.config.providers {
                #expect(RuntimeCredentialAccount.account(for: provider.name) == provider.keychainAccount)
            }
        }
        #expect(DotenvCredentialStore.providerEnvironmentKeys["anthropic"] == ["ANTHROPIC_API_KEY", "CLAUDE_API_KEY"])
    }

    @Test func tracingFollowsConfigDefaultsAndSwitch() {
        // The generated .env.development.example leaves options empty: empty means "use config".
        let blank = DotenvCredentialStore(values: [
            "LANGSMITH_API_KEY": "trace", "LANGSMITH_PROJECT": "", "LANGSMITH_INCLUDE_CONTENT": "",
            "LANGSMITH_ENDPOINT": "", "LANGSMITH_WORKSPACE_ID": "",
        ]).tracingOptions
        #expect(blank?.project == AppConfig.development.langSmith.project)
        #expect(blank?.includeContent == AppConfig.development.langSmith.includeContent)
        #expect(blank?.endpoint == nil)

        let disabled = DotenvCredentialStore(values: ["LANGSMITH_API_KEY": "trace"], config: .production)
        #expect(disabled.tracingOptions == nil)
    }

    @Test func runtimeLaunchCarriesTheConfiguredLogLevel() {
        let uv = URL(fileURLWithPath: "/usr/bin/true")
        let package = URL(fileURLWithPath: "/tmp/intelligence")
        let withLevel = RuntimeLaunchConfiguration.developmentUV(
            uvExecutable: uv, intelligencePackage: package, provider: "fake", hostVersion: "t",
            logLevel: AppConfig.development.runtimeLogLevel.rawValue
        )
        let arguments = withLevel.arguments
        if let index = arguments.firstIndex(of: "--log-level") {
            #expect(arguments[index + 1] == "debug")
        } else {
            Issue.record("expected --log-level in runtime arguments")
        }
        let without = RuntimeLaunchConfiguration.developmentUV(
            uvExecutable: uv, intelligencePackage: package, provider: "fake", hostVersion: "t"
        )
        #expect(!without.arguments.contains("--log-level"))
    }
}
