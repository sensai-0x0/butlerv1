import ButlerCore
import SwiftUI

/// Meeting note → project update, as three calm steps with one primary action each:
/// prepare the update, approve the changes, done. Nothing is written without approval.
struct ReviewView: View {
    @ObservedObject var viewModel: ButlerConsoleViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: ButlerTheme.Space.sm) {
            switch viewModel.reviewPhase {
            case .note: notePhase
            case .changes: changesPhase
            case .done: donePhase
            }
        }
        .padding(ButlerTheme.Space.md)
    }

    private var notePhase: some View {
        VStack(alignment: .leading, spacing: ButlerTheme.Space.sm) {
            Text("Meeting note").font(PanelFont.title)
            TextEditor(text: $viewModel.rawNoteText)
                .font(PanelFont.body)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: ButlerTheme.Radius.sm).fill(ButlerTheme.raised))
                .overlay(RoundedRectangle(cornerRadius: ButlerTheme.Radius.sm).strokeBorder(ButlerTheme.line))
                .accessibilityLabel("Meeting note text")
            if viewModel.statusBanner.hasPrefix("Blocked") || viewModel.statusBanner.hasPrefix("Rejected path") {
                Text(viewModel.statusBanner).font(PanelFont.caption).foregroundStyle(ButlerTheme.record)
            }
            HStack {
                Button(viewModel.isWorking ? "Preparing…" : "Prepare update") {
                    Task { await viewModel.prepareUpdate() }
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(viewModel.isWorking)
                Button("Open a note…") { viewModel.loadNoteFile() }.buttonStyle(QuietButtonStyle())
            }
        }
    }

    private var changesPhase: some View {
        VStack(alignment: .leading, spacing: ButlerTheme.Space.sm) {
            Text(viewModel.extraction.map { "Update \($0.projectName)" } ?? "Proposed changes").font(PanelFont.title)
            Text("Edit anything before you approve. Butler writes only these fields.")
                .font(PanelFont.caption)
                .foregroundStyle(ButlerTheme.muted)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach($viewModel.fieldDiffs) { $diff in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(diff.field).font(PanelFont.caption.weight(.medium))
                                Spacer()
                                if let current = diff.currentValue, !current.isEmpty, current != diff.proposedValue {
                                    Text("was \(current)").font(PanelFont.caption).foregroundStyle(ButlerTheme.muted).lineLimit(1)
                                }
                            }
                            TextField(diff.field, text: $diff.proposedValue)
                                .textFieldStyle(.roundedBorder)
                                .font(PanelFont.body)
                        }
                    }
                    if let extraction = viewModel.extraction {
                        DisclosureGroup("Where this came from") {
                            ForEach(extraction.decisions + extraction.risks + extraction.actionItems) { fact in
                                Text("Line \(fact.sourceSpan.lineNumber): “\(fact.sourceSpan.quotedText)”")
                                    .font(PanelFont.caption)
                                    .foregroundStyle(ButlerTheme.muted)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .font(PanelFont.caption)
                    }
                }
            }
            HStack {
                Button("Approve and write") { Task { await viewModel.approveAndCommitWrite() } }
                    .buttonStyle(PrimaryButtonStyle(tone: ButlerTheme.listen, foreground: ButlerTheme.onAccent))
                    .keyboardShortcut(.defaultAction)
                Button("Reject") { Task { await viewModel.rejectWrite() } }.buttonStyle(QuietButtonStyle())
            }
        }
    }

    private var donePhase: some View {
        VStack(alignment: .leading, spacing: ButlerTheme.Space.sm) {
            Text("Project updated").font(PanelFont.title)
            Text(viewModel.statusBanner).font(PanelFont.body).foregroundStyle(ButlerTheme.muted)
            HStack {
                Button("Done") {
                    viewModel.reviewPhase = .note
                    viewModel.open(.home)
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                Button("Save as a workflow") { Task { await viewModel.saveCurrentAsWorkflow() } }
                    .buttonStyle(QuietButtonStyle())
            }
        }
    }
}
