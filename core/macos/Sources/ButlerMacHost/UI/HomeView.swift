import ButlerCore
import SwiftUI

/// Home: the suggestion (if any), what Chrome is doing now, and the saved workflow library.
struct HomeView: View {
    @ObservedObject var viewModel: ButlerConsoleViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ButlerTheme.Space.xs) {
                if !viewModel.butlerEnabled {
                    paused
                } else {
                    if let candidate = viewModel.activeCandidate {
                        SectionLabel(title: "Suggestion")
                        PanelRow(
                            title: "Turn this note into a project update",
                            subtitle: candidate.evidence.reason,
                            action: { viewModel.startReview() },
                            leading: { BeadThread(count: 3, live: true) }
                        )
                        .keyboardShortcut(.defaultAction)
                    }
                    chromeSection
                }
                librarySection
            }
            .padding(.horizontal, ButlerTheme.Space.xs)
            .padding(.vertical, ButlerTheme.Space.xs)
        }
    }

    private var paused: some View {
        VStack(alignment: .leading, spacing: ButlerTheme.Space.sm) {
            Text("Butler is paused. Nothing is being watched or recorded.").font(PanelFont.body)
            Button("Resume Butler") { Task { await viewModel.setButlerEnabled(true) } }
                .buttonStyle(PrimaryButtonStyle())
        }
        .padding(ButlerTheme.Space.sm)
    }

    @ViewBuilder
    private var chromeSection: some View {
        let runs = viewModel.chromeActivity?.runs ?? []
        if runs.isEmpty {
            SectionLabel(title: "In Chrome")
            Text(viewModel.chromeConnected
                 ? "Move between your tabs. Butler names the workflow once it recognises one."
                 : "Open Chrome with the Butler extension to see your workflows here.")
                .font(PanelFont.body)
                .foregroundStyle(ButlerTheme.muted)
                .padding(.horizontal, ButlerTheme.Space.sm)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            let now = Int64(Date().timeIntervalSince1970 * 1000)
            ForEach(Array(runs.enumerated()), id: \.element.id) { index, run in
                if index == 0 { SectionLabel(title: run.live ? "Now in Chrome" : "Last seen in Chrome") }
                if index == 1 { SectionLabel(title: "Earlier") }
                PanelRow(
                    title: run.workflow?.name ?? "Not a workflow yet",
                    subtitle: run.sites.joined(separator: ", "),
                    accessory: run.live ? "Now" : RelativeTime.string(fromMs: run.endedAt, nowMs: now),
                    emphasised: run.workflow != nil,
                    leading: { BeadThread(count: run.sites.count, live: run.live, named: run.workflow != nil) }
                )
            }
        }
    }

    @ViewBuilder
    private var librarySection: some View {
        SectionLabel(title: "Saved workflows")
        if viewModel.savedWorkflows.isEmpty {
            Text("Workflows you build in Chrome, or save after a review, appear here.")
                .font(PanelFont.body)
                .foregroundStyle(ButlerTheme.muted)
                .padding(.horizontal, ButlerTheme.Space.sm)
                .fixedSize(horizontal: false, vertical: true)
        }
        ForEach(viewModel.savedWorkflows) { workflow in
            PanelRow(
                title: workflow.name,
                subtitle: workflow.workflowID.hasPrefix("wf_chrome_")
                    ? "\(workflow.steps.count) steps, recorded in Chrome"
                    : "\(workflow.steps.count) steps",
                leading: { BeadThread(count: workflow.steps.count, live: false) }
            )
            .contextMenu {
                Button("Forget “\(workflow.name)”", role: .destructive) {
                    Task { await viewModel.deleteSavedWorkflow(id: workflow.workflowID) }
                }
            }
        }
    }
}
