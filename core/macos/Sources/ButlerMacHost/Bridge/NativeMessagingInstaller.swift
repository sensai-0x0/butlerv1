import ButlerCore
import Foundation
import os

private let installLogger = Logger(subsystem: "com.metacogna.butler", category: "bridge")

/// Chrome's native messaging host manifest (`<host>.json`).
public struct NativeMessagingHostManifest: Codable, Equatable, Sendable {
    public var name: String
    public var description: String
    public var path: String
    public var type: String
    public var allowedOrigins: [String]

    enum CodingKeys: String, CodingKey {
        case name, description, path, type
        case allowedOrigins = "allowed_origins"
    }
}

/// A Chromium-family browser and where it looks for native messaging hosts,
/// relative to `~/Library/Application Support`.
///
/// Google Chrome for Testing is deliberately absent: Playwright runs it, and the e2e suite
/// installs its own fake host there, so a real Butler must never claim that folder.
public struct ChromiumBrowser: Equatable, Sendable {
    public let name: String
    public let supportPath: String

    public static let all: [ChromiumBrowser] = [
        ChromiumBrowser(name: "Google Chrome", supportPath: "Google/Chrome"),
        ChromiumBrowser(name: "Google Chrome Beta", supportPath: "Google/Chrome Beta"),
        ChromiumBrowser(name: "Google Chrome Canary", supportPath: "Google/Chrome Canary"),
        ChromiumBrowser(name: "Chromium", supportPath: "Chromium"),
        ChromiumBrowser(name: "Microsoft Edge", supportPath: "Microsoft Edge"),
        ChromiumBrowser(name: "Brave", supportPath: "BraveSoftware/Brave-Browser"),
        ChromiumBrowser(name: "Vivaldi", supportPath: "Vivaldi"),
    ]
}

public enum NativeMessagingInstallError: Error, Equatable, Sendable {
    case helperPathNotAbsolute
    case helperNotExecutable
    case invalidOrigin
}

public enum NativeMessagingInstallOutcome: Equatable, Sendable {
    case written
    case updated
    case unchanged
    case failed
}

public struct NativeMessagingInstallResult: Equatable, Sendable {
    public let browser: ChromiumBrowser
    public let outcome: NativeMessagingInstallOutcome
}

/// Writes or repairs the bridge's native messaging manifest for every installed
/// Chromium-family browser. Validates everything before writing; never logs paths.
public struct NativeMessagingInstaller: Sendable {
    public static let manifestDescription = "Butler local workflow companion bridge"
    private static let hostsFolder = "NativeMessagingHosts"
    private static let folderPermissions = 0o755
    private static let filePermissions = 0o644

    public let appSupportDirectory: URL
    public let browsers: [ChromiumBrowser]

    public init(appSupportDirectory: URL? = nil, browsers: [ChromiumBrowser] = ChromiumBrowser.all) {
        self.appSupportDirectory = appSupportDirectory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.browsers = browsers
    }

    /// The manifest for the pinned extension plus any validated extra origins.
    public func manifest(helperPath: String, extraOrigins: [String] = []) throws -> NativeMessagingHostManifest {
        try Self.validateHelper(helperPath)
        guard extraOrigins.allSatisfy(BridgeIdentity.isChromeExtensionOrigin) else {
            throw NativeMessagingInstallError.invalidOrigin
        }
        let origins = [BridgeIdentity.chromeExtensionOrigin] + extraOrigins
        let unique = origins.enumerated().filter { index, origin in origins.firstIndex(of: origin) == index }.map(\.element)
        return NativeMessagingHostManifest(
            name: BridgeIdentity.nativeHostName,
            description: Self.manifestDescription,
            path: helperPath,
            type: "stdio",
            allowedOrigins: unique
        )
    }

    public func installedBrowsers() -> [ChromiumBrowser] {
        browsers.filter { browser in
            var isDirectory: ObjCBool = false
            let path = appSupportDirectory.appendingPathComponent(browser.supportPath).path
            return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
        }
    }

    public func manifestURL(for browser: ChromiumBrowser) -> URL {
        appSupportDirectory
            .appendingPathComponent(browser.supportPath)
            .appendingPathComponent(Self.hostsFolder)
            .appendingPathComponent("\(BridgeIdentity.nativeHostName).json")
    }

    /// Ensures every installed browser has the expected manifest. Throws only for invalid
    /// input (before any write); per-browser write problems come back as `.failed`.
    public func sync(helperPath: String, extraOrigins: [String] = []) throws -> [NativeMessagingInstallResult] {
        let expected = try manifest(helperPath: helperPath, extraOrigins: extraOrigins)
        let results = installedBrowsers().map { browser in
            NativeMessagingInstallResult(browser: browser, outcome: install(expected, for: browser))
        }
        let failed = results.filter { $0.outcome == .failed }.count
        installLogger.info("Native messaging sync: \(results.count, privacy: .public) browsers, \(failed, privacy: .public) failed")
        return results
    }

    private func install(_ expected: NativeMessagingHostManifest, for browser: ChromiumBrowser) -> NativeMessagingInstallOutcome {
        let url = manifestURL(for: browser)
        let existing = try? JSONDecoder().decode(NativeMessagingHostManifest.self, from: Data(contentsOf: url))
        if existing == expected { return .unchanged }
        let existed = FileManager.default.fileExists(atPath: url.path)
        do {
            try write(expected, to: url)
            return existed ? .updated : .written
        } catch {
            installLogger.error("Native messaging manifest write failed for a browser")
            return .failed
        }
    }

    private func write(_ manifest: NativeMessagingHostManifest, to url: URL) throws {
        let fm = FileManager.default
        let folder = url.deletingLastPathComponent()
        try fm.createDirectory(
            at: folder,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: Self.folderPermissions]
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(manifest).write(to: url, options: .atomic)
        try fm.setAttributes([.posixPermissions: Self.filePermissions], ofItemAtPath: url.path)
    }

    private static func validateHelper(_ path: String) throws {
        let url = URL(fileURLWithPath: path)
        guard path.hasPrefix("/"), !url.pathComponents.contains("..") else {
            throw NativeMessagingInstallError.helperPathNotAbsolute
        }
        guard FileManager.default.isExecutableFile(atPath: path) else {
            throw NativeMessagingInstallError.helperNotExecutable
        }
    }

    /// Finds `butler-bridge-host` inside `Butler.app/Contents/Helpers/`, or next to the
    /// executable during local development. Nil under a bare `swift run`.
    public static func bundledHelperPath(
        bundleURL: URL = Bundle.main.bundleURL,
        executableURL: URL? = Bundle.main.executableURL
    ) -> String? {
        let executableDir = executableURL?.deletingLastPathComponent()
        let candidates = [
            bundleURL.appendingPathComponent("Contents/Helpers/butler-bridge-host"),
            executableDir?.appendingPathComponent("butler-bridge-host"),
            executableDir?.appendingPathComponent("../Helpers/butler-bridge-host").standardized,
        ].compactMap { $0 }
        return candidates.map(\.path).first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}
