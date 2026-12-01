import ButlerCore
@testable import ButlerMacHostKit
import Foundation
import Testing

private let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()

/// A throwaway "~/Library/Application Support" with an executable fake helper.
private struct FakeHome {
    let root: URL
    let appSupport: URL
    let helperPath: String

    init(browsers: [String] = []) throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("btlr-nm-\(UUID().uuidString.prefix(8))")
        appSupport = root.appendingPathComponent("Application Support")
        let fm = FileManager.default
        try fm.createDirectory(at: appSupport, withIntermediateDirectories: true)
        for path in browsers {
            try fm.createDirectory(at: appSupport.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        let helper = root.appendingPathComponent("Butler.app/Contents/Helpers/butler-bridge-host")
        try fm.createDirectory(at: helper.deletingLastPathComponent(), withIntermediateDirectories: true)
        fm.createFile(atPath: helper.path, contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: 0o755])
        helperPath = helper.path
    }

    var installer: NativeMessagingInstaller { NativeMessagingInstaller(appSupportDirectory: appSupport) }

    func manifestURL(_ browserPath: String) -> URL {
        appSupport.appendingPathComponent(browserPath)
            .appendingPathComponent("NativeMessagingHosts/\(BridgeIdentity.nativeHostName).json")
    }

    func cleanup() { try? FileManager.default.removeItem(at: root) }
}

private func posixPermissions(_ url: URL) throws -> Int {
    ((try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions]) as? NSNumber)?.intValue ?? -1
}

@Suite("Bridge identity")
struct BridgeIdentityTests {
    @Test("Swift constants match shared/bridge/identity.json")
    func matchesSharedIdentity() throws {
        let data = try Data(contentsOf: repoRoot.appendingPathComponent("shared/bridge/identity.json"))
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let chrome = try #require(json["chromeExtension"] as? [String: Any])
        #expect(BridgeIdentity.nativeHostName == json["nativeHostName"] as? String)
        #expect(BridgeIdentity.chromeExtensionID == chrome["id"] as? String)
        #expect(BridgeIdentity.chromeExtensionOrigin == "chrome-extension://\(BridgeIdentity.chromeExtensionID)/")
    }

    @Test("Normalises a pasted ID or origin and rejects anything else", arguments: [
        ("abcdefghijklmnopabcdefghijklmnop", "chrome-extension://abcdefghijklmnopabcdefghijklmnop/"),
        ("  chrome-extension://abcdefghijklmnopabcdefghijklmnop/ ", "chrome-extension://abcdefghijklmnopabcdefghijklmnop/"),
        ("chrome-extension://abcdefghijklmnopabcdefghijklmnop", "chrome-extension://abcdefghijklmnopabcdefghijklmnop/"),
        ("ABCDEFGHIJKLMNOPABCDEFGHIJKLMNOP", nil),
        ("abcdefghijklmnopabcdefghijklmnoq", nil),
        ("abc", nil),
        ("https://evil.example/", nil),
        ("chrome-extension://abcdefghijklmnopabcdefghijklmnop/*", nil),
        ("", nil),
    ] as [(String, String?)])
    func normalisesOrigins(input: String, expected: String?) {
        #expect(BridgeIdentity.chromeExtensionOrigin(fromUserInput: input) == expected)
    }
}

@Suite("Native messaging host manifest")
struct NativeMessagingManifestTests {
    @Test("Builds a stdio manifest for the pinned extension")
    func buildsManifest() throws {
        let home = try FakeHome()
        defer { home.cleanup() }
        let manifest = try home.installer.manifest(helperPath: home.helperPath)
        #expect(manifest.name == BridgeIdentity.nativeHostName)
        #expect(manifest.type == "stdio")
        #expect(manifest.path == home.helperPath)
        #expect(manifest.allowedOrigins == [BridgeIdentity.chromeExtensionOrigin])

        let json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(manifest)) as? [String: Any])
        #expect(Set(json.keys) == ["name", "description", "path", "type", "allowed_origins"])
    }

    @Test("Adds valid extra origins once, after the pinned one")
    func extraOrigins() throws {
        let home = try FakeHome()
        defer { home.cleanup() }
        let extra = "chrome-extension://abcdefghijklmnopabcdefghijklmnop/"
        let manifest = try home.installer.manifest(
            helperPath: home.helperPath,
            extraOrigins: [extra, extra, BridgeIdentity.chromeExtensionOrigin]
        )
        #expect(manifest.allowedOrigins == [BridgeIdentity.chromeExtensionOrigin, extra])
    }

    @Test("Rejects relative, traversing, or non-executable helper paths")
    func rejectsBadHelperPaths() throws {
        let home = try FakeHome()
        defer { home.cleanup() }
        #expect(throws: NativeMessagingInstallError.helperPathNotAbsolute) {
            _ = try home.installer.manifest(helperPath: "Butler.app/Contents/Helpers/butler-bridge-host")
        }
        #expect(throws: NativeMessagingInstallError.helperPathNotAbsolute) {
            _ = try home.installer.manifest(helperPath: home.root.path + "/../x/butler-bridge-host")
        }
        #expect(throws: NativeMessagingInstallError.helperNotExecutable) {
            _ = try home.installer.manifest(helperPath: home.root.appendingPathComponent("missing").path)
        }
    }

    @Test("Rejects invalid extra origins instead of writing them")
    func rejectsInvalidOrigins() throws {
        let home = try FakeHome()
        defer { home.cleanup() }
        #expect(throws: NativeMessagingInstallError.invalidOrigin) {
            _ = try home.installer.manifest(helperPath: home.helperPath, extraOrigins: ["https://evil.example/"])
        }
    }
}

@Suite("Native messaging installer: sync")
struct NativeMessagingSyncTests {
    @Test("Writes manifests only for installed Chromium-family browsers")
    func writesForInstalledBrowsersOnly() throws {
        let home = try FakeHome(browsers: ["Google/Chrome", "Chromium"])
        defer { home.cleanup() }
        let report = try home.installer.sync(helperPath: home.helperPath)

        #expect(report.map(\.browser.name).sorted() == ["Chromium", "Google Chrome"])
        #expect(report.allSatisfy { $0.outcome == .written })
        #expect(FileManager.default.fileExists(atPath: home.manifestURL("Google/Chrome").path))
        #expect(FileManager.default.fileExists(atPath: home.manifestURL("Chromium").path))
        #expect(!FileManager.default.fileExists(atPath: home.appSupport.appendingPathComponent("Microsoft Edge").path))
    }

    @Test("No browsers installed means nothing written")
    func noBrowsers() throws {
        let home = try FakeHome()
        defer { home.cleanup() }
        #expect(try home.installer.sync(helperPath: home.helperPath).isEmpty)
    }

    @Test("Written file is valid JSON, 0644, inside a 0755 folder")
    func fileShapeAndPermissions() throws {
        let home = try FakeHome(browsers: ["Google/Chrome"])
        defer { home.cleanup() }
        _ = try home.installer.sync(helperPath: home.helperPath)
        let url = home.manifestURL("Google/Chrome")
        let decoded = try JSONDecoder().decode(NativeMessagingHostManifest.self, from: Data(contentsOf: url))
        #expect(decoded == (try home.installer.manifest(helperPath: home.helperPath)))
        #expect(try posixPermissions(url) & 0o777 == 0o644)
        #expect(try posixPermissions(url.deletingLastPathComponent()) & 0o777 == 0o755)
    }

    @Test("An already-correct manifest is left untouched")
    func unchangedIsUntouched() throws {
        let home = try FakeHome(browsers: ["Google/Chrome"])
        defer { home.cleanup() }
        _ = try home.installer.sync(helperPath: home.helperPath)
        let url = home.manifestURL("Google/Chrome")
        let past = Date(timeIntervalSince1970: 1_000_000)
        try FileManager.default.setAttributes([.modificationDate: past], ofItemAtPath: url.path)

        let report = try home.installer.sync(helperPath: home.helperPath)
        #expect(report.map(\.outcome) == [.unchanged])
        let mtime = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
        #expect(mtime == past)
    }

    @Test("A stale helper path or a corrupt file is rewritten")
    func staleIsRewritten() throws {
        let home = try FakeHome(browsers: ["Google/Chrome", "Chromium"])
        defer { home.cleanup() }
        _ = try home.installer.sync(helperPath: home.helperPath)

        var stale = try home.installer.manifest(helperPath: home.helperPath)
        stale.path = "/Applications/Old/Butler.app/Contents/Helpers/butler-bridge-host"
        try JSONEncoder().encode(stale).write(to: home.manifestURL("Google/Chrome"))
        try Data("{not json".utf8).write(to: home.manifestURL("Chromium"))

        let report = try home.installer.sync(helperPath: home.helperPath)
        #expect(report.allSatisfy { $0.outcome == .updated })
        let fixed = try JSONDecoder().decode(NativeMessagingHostManifest.self, from: Data(contentsOf: home.manifestURL("Google/Chrome")))
        #expect(fixed.path == home.helperPath)
    }

    @Test("A write failure is reported per browser without stopping the others")
    func writeFailureIsReported() throws {
        let home = try FakeHome(browsers: ["Google/Chrome", "Chromium"])
        defer { home.cleanup() }
        // A plain file where the NativeMessagingHosts folder should be makes the write fail.
        FileManager.default.createFile(
            atPath: home.appSupport.appendingPathComponent("Chromium/NativeMessagingHosts").path,
            contents: Data()
        )
        let report = try home.installer.sync(helperPath: home.helperPath)
        let byName = Dictionary(uniqueKeysWithValues: report.map { ($0.browser.name, $0.outcome) })
        #expect(byName["Google Chrome"] == .written)
        #expect(byName["Chromium"] == .failed)
    }

    @Test("Invalid input fails before anything is written")
    func validatesBeforeWriting() throws {
        let home = try FakeHome(browsers: ["Google/Chrome"])
        defer { home.cleanup() }
        #expect(throws: NativeMessagingInstallError.invalidOrigin) {
            _ = try home.installer.sync(helperPath: home.helperPath, extraOrigins: ["nope"])
        }
        #expect(!FileManager.default.fileExists(atPath: home.manifestURL("Google/Chrome").path))
    }

    @Test("Known browsers include Chrome, Chromium, Edge and Brave")
    func browserTable() {
        let paths = Set(ChromiumBrowser.all.map(\.supportPath))
        #expect(paths.isSuperset(of: ["Google/Chrome", "Chromium", "Microsoft Edge", "BraveSoftware/Brave-Browser"]))
    }

    @Test("Never claims Chrome for Testing, which the Playwright suite owns")
    func skipsTestBrowser() throws {
        #expect(!ChromiumBrowser.all.map(\.supportPath).contains("Google/Chrome for Testing"))
        let home = try FakeHome(browsers: ["Google/Chrome for Testing"])
        defer { home.cleanup() }
        #expect(try home.installer.sync(helperPath: home.helperPath).isEmpty)
    }
}

@Suite("Bundled helper lookup")
struct BundledHelperTests {
    @Test("Finds the helper inside an app bundle's Contents/Helpers")
    func findsHelperInBundle() throws {
        let home = try FakeHome()
        defer { home.cleanup() }
        let bundleURL = home.root.appendingPathComponent("Butler.app")
        #expect(NativeMessagingInstaller.bundledHelperPath(bundleURL: bundleURL, executableURL: nil) == home.helperPath)
    }

    @Test("Returns nil when no helper is bundled")
    func nilWhenMissing() {
        let missing = URL(fileURLWithPath: "/nonexistent/Butler.app")
        #expect(NativeMessagingInstaller.bundledHelperPath(bundleURL: missing, executableURL: nil) == nil)
    }
}

@Suite("Native messaging status text")
struct NativeMessagingStatusTextTests {
    private let chrome = ChromiumBrowser(name: "Google Chrome", supportPath: "Google/Chrome")
    private let edge = ChromiumBrowser(name: "Microsoft Edge", supportPath: "Microsoft Edge")

    @Test("No browsers asks the user to install one")
    func noBrowsers() {
        #expect(NativeMessagingStatusText.summary([]) == NativeMessagingStatusText.noBrowsers)
    }

    @Test("All ready lists the browsers")
    func allReady() {
        let text = NativeMessagingStatusText.summary([
            NativeMessagingInstallResult(browser: chrome, outcome: .unchanged),
            NativeMessagingInstallResult(browser: edge, outcome: .written),
        ])
        #expect(text == "Chrome connection ready for Google Chrome, Microsoft Edge.")
    }

    @Test("Failures name the browser and the fix, without paths")
    func partialFailure() {
        let text = NativeMessagingStatusText.summary([
            NativeMessagingInstallResult(browser: chrome, outcome: .updated),
            NativeMessagingInstallResult(browser: edge, outcome: .failed),
        ])
        #expect(text.contains("Ready for Google Chrome."))
        #expect(text.contains("Couldn’t set up Microsoft Edge"))
        #expect(!text.contains("/"))
    }
}
