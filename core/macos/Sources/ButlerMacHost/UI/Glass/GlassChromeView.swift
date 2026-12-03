import ButlerCore
import SwiftUI

/// What Chrome sent: whether it is connected, the workflows it recorded (kept or discarded here),
/// and recent runs. Chrome sends site and workflow names only, never page content or addresses.
struct GlassChromeView: View {
    let services: GlassServices
    @ObservedObject var state: GlassPanelState
    @ObservedObject var console: ButlerConsoleViewModel
    @ObservedObject var library: RoutineLibrary
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(services: GlassServices) {
        self.services = services
        state = services.state
        console = services.console
        library = services.library
    }

    var body: some View {
        VStack(spacing: 0) {
            GlassViewHeader(backTitle: state.navigation.backTitle, title: "From Chrome", onBack: state.back)
            if console.chromeConnected || !library.chromeDrafts.isEmpty || console.chromeActivity != nil {
                ScrollView { connected }
            } else {
                GlassEmpty(title: "Chrome isn’t connected yet",
                           detail: "Install the Butler extension in Chrome, then grant a site. Chrome sends site and workflow names only, never page content or addresses.",
                           actionTitle: "Show me how") { state.go(.studio(.settings)) }
                Spacer(minLength: 0)
            }
        }
        .task { await console.refreshBridgeStatus() }
    }

    private var connected: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Circle().fill(console.chromeConnected ? Glass.enso : Glass.idle).frame(width: 7, height: 7)
                Text(console.chromeConnected ? "Chrome is connected" : "Chrome is offline")
                    .font(Glass.body).foregroundStyle(Glass.ink)
                if let activity = console.chromeActivity {
                    Text(activity.mode == .building ? "Recording \(activity.recordingSteps) steps" : "Listening")
                        .font(Glass.body).foregroundStyle(Glass.ink2)
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            GlassHairline()
            if !library.chromeDrafts.isEmpty {
                GlassSectionLabel(text: "Workflows Chrome recorded")
                ForEach(library.chromeDrafts) { draft in
                    draftRow(draft)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .trailing)))
                }
            }
            if let runs = console.chromeActivity?.runs, !runs.isEmpty {
                GlassSectionLabel(text: "Recent activity")
                ForEach(runs.prefix(5)) { run in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(run.workflow?.name ?? "Unnamed run").font(Glass.rowStrong).foregroundStyle(Glass.ink)
                        Text(runMeta(run)).font(Glass.status).foregroundStyle(Glass.ink2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 5)
                }
            }
        }
        .animation(Glass.move(reduceMotion), value: library.chromeDrafts.map(\.draftId))
    }

    private func draftRow(_ draft: WorkflowDraft) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(draft.name).font(Glass.rowStrong).foregroundStyle(Glass.ink).lineLimit(1)
                Text(draftMeta(draft)).font(Glass.status).foregroundStyle(Glass.ink2).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            Button("Discard") { discard(draft) }.glassButton(.ghost)
            Button("Review") { review(draft) }.glassButton(.primary)
                .help("Map each step in Active Reflection. Nothing runs until you save it.")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func draftMeta(_ draft: WorkflowDraft) -> String {
        let sites = Array(Set(draft.steps.map(\.site))).sorted().prefix(2).joined(separator: ", ")
        let when = Date(timeIntervalSince1970: Double(draft.createdAtMs) / 1000)
            .formatted(.relative(presentation: .named))
        return "\(sites.isEmpty ? "Chrome" : sites), \(Self.steps(draft.steps.count)), \(when)"
    }

    static func steps(_ count: Int) -> String { count == 1 ? "1 step" : "\(count) steps" }

    private func runMeta(_ run: ChromeRun) -> String {
        let sites = run.sites.prefix(2).joined(separator: ", ")
        let state = run.live ? "running now" : Date(timeIntervalSince1970: Double(run.endedAt) / 1000)
            .formatted(.relative(presentation: .named))
        return "\(sites.isEmpty ? "Chrome" : sites), \(Self.steps(run.stepCount)), \(state)"
    }

    private func review(_ draft: WorkflowDraft) {
        Task { await console.openActiveReflection(draftID: draft.draftId) }
        state.go(.studio(.reflection))
    }

    private func discard(_ draft: WorkflowDraft) {
        state.present(GlassSheet(
            title: "Discard “\(draft.name)”?",
            message: "Deletes this recording from Butler on this Mac. This can’t be undone.",
            confirmTitle: "Discard", tone: .danger
        ) { [library, state] in
            Task { await library.deleteChromeDraft(draft) }
            state.showToast("Discarded “\(draft.name)”")
        })
    }
}
