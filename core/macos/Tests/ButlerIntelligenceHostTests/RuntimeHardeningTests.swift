import ButlerCore
@testable import ButlerIntelligenceHost
import Foundation
import Testing

/// Regression guards from the P3.7 security review.
@Suite(.serialized) struct RuntimeHardeningTests {
    /// H1: writing to a runtime that already exited must fail with a typed error, not SIGPIPE-kill the app.
    @Test func writingToAnExitedRuntimeIsATypedErrorNotSIGPIPE() async throws {
        let config = RuntimeLaunchConfiguration(executableURL: URL(fileURLWithPath: "/usr/bin/true"), arguments: [],
                                                inheritedEnvironment: [:], hostVersion: "test")
        let handle = try FoundationRuntimeLauncher().launch(config)
        _ = await handle.waitForExit()
        try await Task.sleep(for: .milliseconds(50))
        var failures = 0
        for _ in 0..<3 {
            do { try await handle.transport.send(Data(repeating: 0x41, count: 70_000)) } catch { failures += 1 }
        }
        #expect(failures == 3)
        await handle.transport.close()
    }

    /// L10: the private working directory must be owned by this user.
    @Test func privateDirectoryOwnerIsChecked() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let dir = RuntimeLaunchConfiguration.privateWorkingDirectory(base: base)
        try FoundationRuntimeLauncher.preparePrivateDirectory(dir)
        let owner = try FileManager.default.attributesOfItem(atPath: dir.path)[.ownerAccountID] as? Int
        #expect(owner == Int(getuid()))
        try? FileManager.default.removeItem(at: base)
    }

    /// L9: names with a trailing newline or other junk never map to a Keychain account.
    @Test(arguments: ["anthropic\n", "anthropic\nx", " anthropic", "ANTHROPIC", "a.b", String(repeating: "a", count: 33)])
    func credentialAccountRejectsMalformedNames(name: String) {
        #expect(RuntimeCredentialAccount.account(for: name) == nil)
    }

    /// L7: dev launches never re-lock or download different packages.
    @Test func developmentLaunchIsLocked() {
        let config = RuntimeLaunchConfiguration.developmentUV(
            uvExecutable: URL(fileURLWithPath: "/opt/uv"), intelligencePackage: URL(fileURLWithPath: "/repo"),
            provider: "fake", hostVersion: "1")
        #expect(config.arguments.contains("--locked"))
    }
}
