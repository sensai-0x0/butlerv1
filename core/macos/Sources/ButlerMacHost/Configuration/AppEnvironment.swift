import Foundation

/// Deployment configuration selected once at process start.
///
/// Debug builds default to `development` and may select another environment with `BUTLER_ENV`.
/// Release builds are always `production`; no environment variable or launch argument can move a
/// signed build into staging or development.
public enum AppEnvironment: String, CaseIterable, Sendable {
    case development
    case staging
    case production

    public static let overrideKey = "BUTLER_ENV"

    /// Unknown debug values fail closed to production rather than silently enabling development.
    public static func resolve(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> AppEnvironment {
        #if DEBUG
        guard let raw = environment[overrideKey] else { return .development }
        return AppEnvironment(rawValue: raw) ?? .production
        #else
        return .production
        #endif
    }

    /// Non-secret settings generated from `config/defaults.yaml` + `config/<environment>.yaml`.
    public var config: AppConfig {
        switch self {
        case .production: .production
        case .staging: .staging
        case .development: .development
        }
    }

    /// Environment-specific Keychain namespace. Production keeps the shipped service name
    /// (`build_config.py` rejects any other).
    public var keychainService: String { config.keychainService }

    /// Keep local databases separate so switching environments can never mix workflow state.
    public var applicationSupportDirectoryName: String { config.appSupportDirectoryName }

    public var applicationSupportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(applicationSupportDirectoryName, isDirectory: true)
    }

    public var usesDotenvCredentials: Bool { config.credentialSource == .dotenv }
}
