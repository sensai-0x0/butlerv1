import AppKit
import ButlerCore
@testable import ButlerMacHostKit
import CryptoKit
import Foundation
import SwiftUI
import Testing

/// Renders the panel to PNGs for design review when BUTLER_SCREENSHOTS points at a directory.
/// Mirrors the Chrome popup's Playwright screenshots so both surfaces can be compared.
@MainActor
@Suite("Panel snapshots")
struct PanelSnapshotTests {
    private func makeViewModel() throws -> ButlerConsoleViewModel {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("butler-snap-\(UUID().uuidString)")
        let store = try EncryptedStore(directoryURL: dir, encryptionKey: SymmetricKey(size: .bits256))
        return ButlerConsoleViewModel(
            controller: Controller(clock: SystemClock()),
            store: store,
            keychain: KeychainService(service: "com.metacogna.butler.tests.\(UUID().uuidString)"),
            notesConnector: LocalMarkdownNotesConnector(),
            projectsDB: LocalProjectsDatabaseConnector(store: store)
        )
    }

    private func sampleActivity(nowMs: Int64) -> ChromeActivity {
        ChromeActivity(
            revision: 1,
            enabled: true,
            mode: .listening,
            recordingSteps: 0,
            runs: [
                ChromeRun(startedAt: nowMs - 300_000, endedAt: nowMs - 5_000, live: true, stepCount: 6,
                          sites: ["Linear", "GitHub", "Claude", "GitHub", "Linear"],
                          workflow: ChromeRunWorkflow(id: "wf_002", name: "Issue to pull request", confidence: 0.98)),
                ChromeRun(startedAt: nowMs - 5_400_000, endedAt: nowMs - 4_800_000, live: false, stepCount: 4,
                          sites: ["Linear", "Claude", "Linear"],
                          workflow: ChromeRunWorkflow(id: "wf_005", name: "Bug triage", confidence: 0.95)),
                ChromeRun(startedAt: nowMs - 9_000_000, endedAt: nowMs - 8_000_000, live: false, stepCount: 2,
                          sites: ["Notion", "Another site"], workflow: nil)
            ]
        )
    }

    /// Renders through a real NSHostingView so AppKit controls and scroll views draw as they do in the app.
    private func render(_ viewModel: ButlerConsoleViewModel, name: String, dark: Bool, into dir: URL) throws {
        let host = NSHostingView(rootView: ButlerPanelView(viewModel: viewModel))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(x: 0, y: 0, width: ButlerTheme.Panel.macWidth, height: ButlerTheme.Panel.macHeight)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = host.appearance
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try png.write(to: dir.appendingPathComponent("mac-\(name)-\(dark ? "dark" : "light").png"))
    }

    @Test("render panel states", .enabled(if: ProcessInfo.processInfo.environment["BUTLER_SCREENSHOTS"] != nil))
    func renderPanelStates() throws {
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["BUTLER_SCREENSHOTS"]!)
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        for dark in [false, true] {
            let home = try makeViewModel()
            home.bridgeListening = true
            home.applyChromeActivity(sampleActivity(nowMs: nowMs))
            home.savedWorkflows = [
                ChromeSavedWorkflow(draftId: "d1", name: "Morning triage", recognizedWorkflowId: "wf_005", createdAtMs: 1,
                                    steps: [ChromeSavedStep(kind: .visit, site: "Linear", place: "Linear issue"),
                                            ChromeSavedStep(kind: .switchTab, site: "Claude", place: "Claude chat"),
                                            ChromeSavedStep(kind: .visit, site: "Linear", place: "Linear issue")]).asWorkflow()
            ]
            try render(home, name: "home", dark: dark, into: dir)

            home.actionsOpen = true
            try render(home, name: "actions", dark: dark, into: dir)

            let review = try makeViewModel()
            review.screen = .review
            try render(review, name: "review", dark: dark, into: dir)

            let empty = try makeViewModel()
            try render(empty, name: "empty", dark: dark, into: dir)
        }
    }
}
