import Foundation

/// Non-secret, per-environment settings. The values are generated from `config/*.yaml` into
/// `Generated/AppConfig+Environments.generated.swift` by `shared/config/build_config.py`, so the
/// signed app never parses YAML or reads configuration from disk. Secrets are never part of it.
public struct AppConfig: Sendable, Equatable {
    public enum LogLevel: String, Sendable, CaseIterable {
        case debug, info, warning, error
    }

    public enum CredentialSource: String, Sendable {
        case dotenv, keychain
    }

    /// A model or tracing provider: where its key is read from, never the key itself.
    public struct Provider: Sendable, Equatable {
        public let name: String
        public let required: Bool
        /// Dotenv names, first non-empty wins (development only).
        public let envKeys: [String]
        public let keychainAccount: String
        public let setupURL: String

        public init(name: String, required: Bool, envKeys: [String], keychainAccount: String, setupURL: String) {
            self.name = name
            self.required = required
            self.envKeys = envKeys
            self.keychainAccount = keychainAccount
            self.setupURL = setupURL
        }
    }

    public struct LangSmith: Sendable, Equatable {
        public let enabled: Bool
        public let project: String
        public let includeContent: Bool

        public init(enabled: Bool, project: String, includeContent: Bool) {
            self.enabled = enabled
            self.project = project
            self.includeContent = includeContent
        }
    }

    public let environment: String
    public let appSupportDirectoryName: String
    public let keychainService: String
    public let credentialSource: CredentialSource
    public let providers: [Provider]
    public let runtimeLogLevel: LogLevel
    public let langSmith: LangSmith

    public init(environment: String, appSupportDirectoryName: String, keychainService: String,
                credentialSource: CredentialSource, providers: [Provider], runtimeLogLevel: LogLevel,
                langSmith: LangSmith) {
        self.environment = environment
        self.appSupportDirectoryName = appSupportDirectoryName
        self.keychainService = keychainService
        self.credentialSource = credentialSource
        self.providers = providers
        self.runtimeLogLevel = runtimeLogLevel
        self.langSmith = langSmith
    }

    public func provider(named name: String) -> Provider? {
        providers.first { $0.name == name }
    }
}
