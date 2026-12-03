import ButlerIntelligenceHost
import Foundation

/// Debug-only credential source for `.env` / `.env.development`.
///
/// Values are parsed into memory and served through `host.credentials.get`; they are never exported
/// into the runtime's process environment, argv, logs, or macOS Keychain. Only known provider keys
/// are addressable, so an arbitrary dotenv entry cannot be retrieved by the model runtime.
public struct DotenvCredentialStore: ProviderCredentialStore, Sendable {
    public enum LoadError: Error, Equatable, Sendable {
        case fileTooLarge
        case invalidLine(Int)
        case unreadable
    }

    public static let fileOverrideKey = "BUTLER_DOTENV_FILE"
    /// Names accepted per provider, from `config/defaults.yaml` (`credentials.providers.*.envKeys`).
    /// The first non-empty value wins, so existing developer files that use `CLAUDE_API_KEY` or
    /// `LANGSMITH_TRACING_KEY` keep working without renaming secrets.
    public static let providerEnvironmentKeys: [String: [String]] = Dictionary(
        uniqueKeysWithValues: AppConfig.development.providers.map { ($0.name, $0.envKeys) }
    )
    private static let accountProviders: [String: String] = Dictionary(
        uniqueKeysWithValues: providerEnvironmentKeys.keys.compactMap { provider in
            RuntimeCredentialAccount.account(for: provider).map { ($0, provider) }
        }
    )

    private let values: [String: String]
    public let tracingOptions: LangSmithTracingOptions?

    /// `config` supplies the tracing switch and defaults; development is the only dotenv environment.
    public init(values: [String: String], config: AppConfig = .development) {
        self.values = values
        self.tracingOptions = config.langSmith.enabled ? Self.makeTracingOptions(values, defaults: config.langSmith) : nil
    }

    /// Loads `.env` first, then overlays `.env.development`, from the working directory and repo.
    /// An explicit `BUTLER_DOTENV_FILE` is the only file read.
    public static func loadDevelopment(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        currentDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath),
        config: AppConfig = .development
    ) throws -> DotenvCredentialStore {
        let fm = FileManager.default
        if let explicit = environment[fileOverrideKey], !explicit.isEmpty {
            let url = explicit.hasPrefix("/")
                ? URL(fileURLWithPath: explicit)
                : currentDirectory.appendingPathComponent(explicit)
            return try load(files: [url], fileManager: fm, config: config)
        }

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // Security
            .deletingLastPathComponent()  // ButlerMacHost
            .deletingLastPathComponent()  // Sources
            .deletingLastPathComponent()  // macos
            .deletingLastPathComponent()  // core
            .deletingLastPathComponent()  // repository root
        // `.env.development` always wins over any `.env`; within a tier, the working directory wins
        // over the repository root.
        let candidates = [
            currentDirectory.appendingPathComponent(".env"),
            repoRoot.appendingPathComponent(".env"),
            currentDirectory.appendingPathComponent(".env.development"),
            repoRoot.appendingPathComponent(".env.development"),
        ]
        return try load(files: candidates, fileManager: fm, config: config)
    }

    /// Reads files in order; later files win. Missing files are skipped.
    static func load(files: [URL], fileManager: FileManager = .default,
                     config: AppConfig = .development) throws -> DotenvCredentialStore {
        var merged: [String: String] = [:]
        var seen = Set<String>()
        for url in files where fileManager.fileExists(atPath: url.path) && seen.insert(url.path).inserted {
            merged.merge(try parseFile(url), uniquingKeysWith: { _, later in later })
        }
        return DotenvCredentialStore(values: merged, config: config)
    }

    public static func parseFile(_ url: URL) throws -> [String: String] {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber else { throw LoadError.unreadable }
        guard size.intValue <= 1_048_576 else { throw LoadError.fileTooLarge }
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) else { throw LoadError.unreadable }
        return try parse(text)
    }

    /// Minimal dotenv syntax: comments, `export`, single/double quotes, and common escapes.
    /// No shell expansion or command execution is supported.
    public static func parse(_ text: String) throws -> [String: String] {
        var values: [String: String] = [:]
        for (offset, rawLine) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            var line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            if offset == 0 { line = line.trimmingCharacters(in: CharacterSet(charactersIn: "\u{feff}")) }
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("export ") { line.removeFirst("export ".count) }
            guard let separator = line.firstIndex(of: "=") else { throw LoadError.invalidLine(offset + 1) }
            let key = line[..<separator].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty,
                  key.range(of: #"^[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) != nil else {
                throw LoadError.invalidLine(offset + 1)
            }
            guard let value = parseValue(line[line.index(after: separator)...]) else {
                throw LoadError.invalidLine(offset + 1)
            }
            values[key] = value
        }
        return values
    }

    private static func parseValue(_ raw: Substring) -> String? {
        var value = String(raw).trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 {
            value.removeFirst()
            value.removeLast()
            return value
                .replacingOccurrences(of: #"\\n"#, with: "\n", options: .regularExpression)
                .replacingOccurrences(of: #"\\r"#, with: "\r", options: .regularExpression)
                .replacingOccurrences(of: #"\\t"#, with: "\t", options: .regularExpression)
                .replacingOccurrences(of: #"\\\""#, with: "\"", options: .regularExpression)
                .replacingOccurrences(of: #"\\\\"#, with: "\\", options: .regularExpression)
        }
        if value.hasPrefix("'"), value.hasSuffix("'"), value.count >= 2 {
            value.removeFirst()
            value.removeLast()
            return value
        }
        // Unquoted inline comments begin at whitespace followed by '#'.
        if let comment = value.range(of: #"\s+#"#, options: .regularExpression) {
            value = String(value[..<comment.lowerBound])
        }
        return value.trimmingCharacters(in: .whitespaces)
    }

    public func runtimeSecret(account: String) async throws -> String? {
        guard let provider = Self.accountProviders[account] else { return nil }
        return secret(for: provider)
    }

    public func hasProviderSecret(provider: String) async -> Bool {
        secret(for: provider) != nil
    }

    public func providerSecret(provider: String) async throws -> String? {
        secret(for: provider)
    }

    /// First non-empty alias, so a blank `ANTHROPIC_API_KEY=` does not mask `CLAUDE_API_KEY`.
    private func secret(for provider: String) -> String? {
        Self.providerEnvironmentKeys[provider]?.compactMap { values[$0] }.first { !$0.isEmpty }
    }

    private static func makeTracingOptions(_ values: [String: String],
                                           defaults: AppConfig.LangSmith) -> LangSmithTracingOptions? {
        // An empty assignment (as in the generated .env.development.example) means "not set".
        func value(_ key: String) -> String? { values[key].flatMap { $0.isEmpty ? nil : $0 } }
        guard providerEnvironmentKeys["langsmith"]?.contains(where: { value($0) != nil }) == true else {
            return nil
        }
        // A LangSmith key makes tracing explicit enough for development. The project defaults to the
        // configured dev project so a dotenv file with only a key still produces traces.
        let project = value("LANGSMITH_PROJECT") ?? value("BUTLER_LANGSMITH_PROJECT") ?? defaults.project
        guard project.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$"#, options: .regularExpression) != nil else {
            return nil
        }
        let endpoint: URL?
        if let raw = value("LANGSMITH_ENDPOINT") {
            guard let url = URL(string: raw), url.scheme == "https", url.host != nil,
                  url.query == nil, url.fragment == nil else { return nil }
            endpoint = url
        } else {
            endpoint = nil
        }
        let workspace = value("LANGSMITH_WORKSPACE_ID").flatMap(UUID.init(uuidString:))
        let includeContent = value("LANGSMITH_INCLUDE_CONTENT").map {
            ["1", "true", "yes", "on"].contains($0.lowercased())
        } ?? defaults.includeContent
        return LangSmithTracingOptions(project: project, endpoint: endpoint, workspaceID: workspace,
                                       includeContent: includeContent)
    }
}
