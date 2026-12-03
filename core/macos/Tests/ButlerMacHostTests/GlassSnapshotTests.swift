import AppKit
import ButlerCore
@testable import ButlerMacHostKit
import CryptoKit
import Foundation
import SwiftUI
import Testing

private struct SnapshotModel: AssistModelPort {
    var privacy: PrivacyStatus { .localOnly }
    func availability() async -> ModelAvailability { .available }
    func run(_ action: AssistAction, text: String) async throws -> String { text }
}

/// Design review for the glass panel: `BUTLER_GLASS_SNAPSHOTS=<dir> swift test --filter GlassSnapshot`
/// writes each view in light and dark as PNGs. Skipped unless the variable is set.
@Suite("Glass snapshots", .enabled(if: ProcessInfo.processInfo.environment["BUTLER_GLASS_SNAPSHOTS"] != nil))
@MainActor
struct GlassSnapshotTests {
    private let output = URL(fileURLWithPath: ProcessInfo.processInfo.environment["BUTLER_GLASS_SNAPSHOTS"] ?? "/dev/null")

    @Test func rendersEveryView() async throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let services = try await makeServices()
        let state = services.state
        let shots: [(String, () -> Void)] = [
            ("1-now-offer", { state.reset() }),
            ("2-now-why", { state.reset(); state.setInspector(true) }),
            ("3-routines", { state.reset(); state.go(.routines) }),
            ("4-chrome", { state.reset(); state.go(.chrome) }),
            ("5-privacy", { state.reset(); state.go(.privacy) }),
            ("6-ask", { state.reset(); state.go(.ask) }),
            ("7-sheet", {
                state.reset(); state.go(.privacy)
                state.present(GlassSheet(title: "Use cloud models?",
                                         message: "Butler sends only the text of a request you make, and forgets the key after each call. Learning and your files stay on this Mac.",
                                         confirmTitle: "Turn on", cancelTitle: "Keep off", tone: .primary) {})
            }),
            ("8-toast", { state.reset(); state.showToast("Forgot “Morning triage”") {} })
        ]
        for scheme in [ColorScheme.light, .dark] {
            for (name, setUp) in shots {
                setUp()
                let screen = CGSize(width: 1512, height: 944)
                // A first pass lets Now measure itself, as it does in the live panel.
                try render(services: services, size: state.desiredSize(screen: screen, running: false),
                           scheme: scheme, to: nil)
                let size = state.desiredSize(screen: screen, running: false)
                try render(services: services, size: size, scheme: scheme,
                           to: output.appendingPathComponent("\(name)-\(scheme == .dark ? "dark" : "light").png"))
            }
            state.dismissSheet()
        }
        // Focus is wider than any screenshot needs; 1280 by 800 shows the sidebar and a Studio tool.
        state.reset()
        state.toggleFocus()
        try render(services: services, size: CGSize(width: 1280, height: 800), scheme: .light,
                   to: output.appendingPathComponent("9-focus-light.png"))
        state.jump(to: .studio(.settings))
        try render(services: services, size: CGSize(width: 1280, height: 800), scheme: .dark,
                   to: output.appendingPathComponent("10-focus-settings-dark.png"))
        state.jump(to: .goals)
        try render(services: services, size: CGSize(width: 1280, height: 800), scheme: .light,
                   to: output.appendingPathComponent("11-focus-goals-light.png"))
    }

    private func render(services: GlassServices, size: CGSize, scheme: ColorScheme, to url: URL?) throws {
        let pad: CGFloat = 40
        let canvas = CGSize(width: size.width + pad * 2, height: size.height + pad * 2)
        let root = ZStack {
            Backdrop(dark: scheme == .dark)
            GlassPanelView(services: services)
                .frame(width: size.width, height: size.height)
                .shadow(color: .black.opacity(0.28), radius: 30, y: 18)
        }
        .frame(width: canvas.width, height: canvas.height)
        .environment(\.colorScheme, scheme)
        .environment(\.glassSnapshot, true)
        .transaction { $0.disablesAnimations = true }

        let host = NSHostingView(rootView: root)
        host.frame = CGRect(origin: .zero, size: canvas)
        host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = host.appearance
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        host.layoutSubtreeIfNeeded()
        guard let url, let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])?.write(to: url)
    }

    private func makeServices() async throws -> GlassServices {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("butler-glass-\(UUID().uuidString)")
        let store = try EncryptedStore(directoryURL: dir, encryptionKey: SymmetricKey(size: .bits256))
        let keychain = KeychainService(service: "com.metacogna.butler.glasstests.\(UUID().uuidString)")
        let defaults = UserDefaults(suiteName: "butler.glass.tests.\(UUID().uuidString)")!
        let console = ButlerConsoleViewModel(controller: Controller(clock: SystemClock()), store: store, keychain: keychain,
                                             notesConnector: LocalMarkdownNotesConnector(),
                                             projectsDB: LocalProjectsDatabaseConnector(store: store))
        let assist = SelectionAssistController(permission: AccessibilityPermission(),
                                               policy: AppPolicy(defaults: defaults), model: SnapshotModel())
        let panel = ButlerPanelModel(assist: assist, notes: LocalMarkdownNotesConnector())
        let library = RoutineLibrary(store: store, defaults: defaults)
        let runner = RoutineRunner(library: library, assist: assist, notes: LocalMarkdownNotesConnector())
        let runtime = IntelligenceRuntimeController(keychain: keychain, audit: nil, configuration: { _, _ in nil },
                                                    defaults: defaults)
        let conversation = ConversationViewModel(store: nil, defaults: defaults) { try await runtime.connection() }
        let supervisor = SupervisorController(store: store, keychain: keychain, consent: keychain, defaults: defaults)
        let services = GlassServices(
            state: GlassPanelState(toastSeconds: 600), console: console, panel: panel,
            settings: PanelSettingsModel(), tracker: FrontmostAppTracker(), library: library, runner: runner,
            conversation: conversation, runtime: runtime, goalCenter: SuggestedGoalCenter(store: nil),
            lessons: LessonCenter(store: nil), supervisor: supervisor
        )

        // Sample data: one live suggestion, three routines, two Chrome recordings, learning on.
        console.activeCandidate = GlassReview.sampleCandidate()
        console.learningEnabled = true
        console.chromeConnected = true
        for (name, steps, done) in [("Morning triage", [RoutineStep.openURL("https://linear.app"), .assist(.extract)], 4),
                                    ("Tidy meeting notes", [RoutineStep.assist(.improve), .replaceSelection], 2),
                                    ("Weekly status", [RoutineStep.assist(.extract), .saveNote(title: "Status")], 1)] {
            await library.save(Routine(name: name, trigger: .manual, steps: steps, manualCompletions: done, createdAtMs: 0))
        }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        try await store.saveWorkflowDraft(WorkflowDraft(draftId: "d1", name: "Triage a new issue", createdAtMs: now - 86_400_000,
            steps: [BrowserStep(stepId: "s1", at: now, kind: .visit, site: "github.com", path: "/issues"),
                    BrowserStep(stepId: "s2", at: now, kind: .click, site: "github.com", path: nil, target: "button")]))
        try await store.saveWorkflowDraft(WorkflowDraft(draftId: "d2", name: "Weekly status report", createdAtMs: now - 3 * 86_400_000,
            steps: [BrowserStep(stepId: "s3", at: now, kind: .visit, site: "docs.google.com", path: "/document")]))
        await library.reloadChromeDrafts()
        return services
    }
}

/// The design canvas's desktop: soft green light behind the glass.
private struct Backdrop: View {
    let dark: Bool

    var body: some View {
        ZStack {
            (dark ? Color(red: 0.11, green: 0.14, blue: 0.125) : Color(red: 0.62, green: 0.69, blue: 0.65))
            RadialGradient(colors: [Color(red: 0.18, green: 0.28, blue: 0.23).opacity(dark ? 0.6 : 0.55), .clear],
                           center: UnitPoint(x: 0.18, y: 0.92), startRadius: 0, endRadius: 520)
            RadialGradient(colors: [Color(red: 0.78, green: 0.84, blue: 0.8).opacity(dark ? 0.12 : 0.55), .clear],
                           center: UnitPoint(x: 0.86, y: 0.08), startRadius: 0, endRadius: 480)
        }
    }
}
