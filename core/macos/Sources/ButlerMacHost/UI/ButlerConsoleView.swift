import AppKit
import ButlerCore
import Foundation
import SwiftUI

public struct ButlerConsoleView: View {
    @ObservedObject public var viewModel: ButlerConsoleViewModel

    public init(viewModel: ButlerConsoleViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                if let logo = BrandAssets.logo() {
                    Image(nsImage: logo)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 22, height: 22)
                        .accessibilityHidden(true)
                }
                Text("Butler · Workflow Mirror")
                    .font(.headline)
                if viewModel.activeCandidate != nil {
                    Text("Butler · 1")
                        .font(.caption.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.15))
                        .clipShape(Capsule())
                }
                Spacer()
                Text(viewModel.statusBanner)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(12)

            Picker("Screen", selection: $viewModel.selectedTab) {
                ForEach(ButlerConsoleViewModel.ConsoleTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)

            Divider()

            Group {
                switch viewModel.selectedTab {
                case .capture: captureView
                case .proposal: proposalView
                case .review: reviewView
                case .library: libraryView
                case .audit: auditView
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var captureView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Meeting Note Input (\(viewModel.sourceRef))")
                    .font(.subheadline.bold())
                Spacer()
                Button("Authorize Notes Folder") { viewModel.pickNotesFolder() }
                Button("Open Note…") { viewModel.loadNoteFile() }
            }
            TextEditor(text: $viewModel.rawNoteText)
                .font(.system(.body, design: .monospaced))
                .border(Color.secondary.opacity(0.3))
            HStack {
                Text("Matched Workflow: Meeting note -> Project update")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Propose DAG Plan ->") {
                    Task { await viewModel.preparePlan() }
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private var proposalView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Proposed DAG Plan (\(viewModel.planSteps.count) steps)")
                    .font(.subheadline.bold())
                Spacer()
                Button("Save Workflow") {
                    Task { await viewModel.saveCurrentAsWorkflow() }
                }
                Button("Run Read Steps & Preview Diff ->") {
                    Task { await viewModel.runReadStepsAndBuildDiff() }
                }
                .buttonStyle(.borderedProminent)
            }
            List {
                ForEach(viewModel.planSteps) { step in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(step.tool).font(.system(.body, design: .monospaced).bold())
                            Spacer()
                            Text(step.riskLevel.rawValue).font(.caption)
                        }
                        Text(step.purpose).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .onMove { from, to in
                    viewModel.planSteps.move(fromOffsets: from, toOffset: to)
                }
                .onDelete { offsets in
                    viewModel.planSteps.remove(atOffsets: offsets)
                }
            }
        }
    }

    private var reviewView: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Source Citations (100% Traceable)")
                    .font(.subheadline.bold())
                if let extraction = viewModel.extraction {
                    List(extraction.decisions + extraction.risks + extraction.actionItems) { fact in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(fact.category.uppercased()): \(fact.value)").font(.caption.bold())
                            Text("L\(fact.sourceSpan.lineNumber): \"\(fact.sourceSpan.quotedText)\"")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Text("Run read steps from Workflow Proposal first.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: 320)

            VStack(alignment: .leading, spacing: 8) {
                Text("Draft Project Update")
                    .font(.subheadline.bold())
                TextEditor(text: $viewModel.draftUpdate)
                    .frame(height: 74)
                    .border(Color.secondary.opacity(0.3))

                if !viewModel.draftCritique.isEmpty {
                    Text("Critique: \(viewModel.draftCritique.joined(separator: " "))")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }

                Text("Projects Database Field-Level Diff")
                    .font(.subheadline.bold())
                List($viewModel.fieldDiffs) { $diff in
                    HStack {
                        Text(diff.field).frame(width: 110, alignment: .leading).font(.caption.bold())
                        Text(diff.currentValue ?? "—").frame(width: 110, alignment: .leading).font(.caption).foregroundStyle(.secondary)
                        TextField("Proposed", text: $diff.proposedValue)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                    }
                }

                HStack {
                    Spacer()
                    Button("Reject") {
                        Task { await viewModel.rejectWrite() }
                    }
                    Button("Approve & Write Record") {
                        Task { await viewModel.approveAndCommitWrite() }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    private var libraryView: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Projects Database (\(viewModel.projectRecords.count) records)")
                    .font(.subheadline.bold())
                List(viewModel.projectRecords) { rec in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(rec.project).font(.caption.bold())
                            Text("· \(rec.status)").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            if let id = rec.recordID {
                                Button("Rollback Last Write") {
                                    Task { await viewModel.rollbackProjectRecord(id: id) }
                                }
                                .font(.caption2)
                            }
                        }
                        if let owner = rec.owner {
                            Text("Owner: \(owner)  Due: \(rec.dueDate ?? "—")")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        if let actions = rec.actionItems, !actions.isEmpty {
                            Text("Actions: \(actions.joined(separator: "; "))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Workflow Library (\(viewModel.savedWorkflows.count) saved)")
                    .font(.subheadline.bold())
                List(viewModel.savedWorkflows) { wf in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(wf.name).font(.caption.bold())
                            Text("v\(wf.version) · \(wf.steps.count) steps · runs: \(wf.usageCount) · \(wf.createdFrom.rawValue)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Forget") {
                            Task { await viewModel.deleteSavedWorkflow(id: wf.workflowID) }
                        }
                        .font(.caption2)
                    }
                }
            }
            .frame(maxWidth: 340)
        }
    }

    private var auditView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SecureField("Gemini Key (stored in non-synced Keychain)", text: $viewModel.geminiInput)
                    .textFieldStyle(.roundedBorder)
                Button("Save Key") {
                    Task { await viewModel.saveGeminiCredential() }
                }
                Toggle("Local Learning", isOn: Binding(
                    get: { viewModel.learningEnabled },
                    set: { next in Task { await viewModel.setLearningOptIn(next) } }
                ))
                Button(viewModel.butlerEnabled ? "Pause Butler" : "Resume Butler") {
                    Task { await viewModel.setButlerEnabled(!viewModel.butlerEnabled) }
                }
                Button("Forget Inferred History") {
                    Task { await viewModel.forgetAllHistory() }
                }
            }

            Text(viewModel.nativeMessagingStatus)
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Chrome connection setup: \(viewModel.nativeMessagingStatus)")

            HStack {
                TextField("Advanced: extra Chrome extension ID", text: $viewModel.chromeExtensionID)
                    .textFieldStyle(.roundedBorder)
                Button("Repair Chrome Connection") {
                    Task { await viewModel.syncNativeMessagingHosts() }
                }
            }

            Text("Bridge: \(viewModel.bridgeListening ? "LISTENING" : "IDLE") · Authorized folders: \(viewModel.authorizedFolders.count) · Tools: \(viewModel.registry.toolsByName.count) · consentGeneration: \(viewModel.consentGeneration)")
                .font(.caption)
                .foregroundStyle(.secondary)

            List(viewModel.auditEvents) { event in
                HStack {
                    Text(event.eventType).font(.system(.caption, design: .monospaced).bold())
                    Text(event.summary).font(.caption)
                    Spacer()
                    Text(event.timestamp).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}
