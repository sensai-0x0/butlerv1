import AppKit
import ButlerCore
import Foundation
import SwiftUI

/// Workflow section: the Source → Plan → Review flow for a meeting note.
struct WorkflowSection: View {
    @ObservedObject var viewModel: ButlerConsoleViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s5) {
            WorkflowStepper(selectedTab: viewModel.selectedTab) { tab in
                viewModel.selectedTab = tab
            }
            workflowContent
        }
    }

    @ViewBuilder private var workflowContent: some View {
        switch viewModel.selectedTab {
        case .capture:
            captureView
                .transition(.opacity.combined(with: .move(edge: .leading)))
        case .proposal:
            proposalView
                .transition(.opacity)
        case .review:
            WorkflowReviewView(viewModel: viewModel)
                .transition(.opacity.combined(with: .move(edge: .trailing)))
        default:
            captureView
        }
    }

    private var captureView: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s5) {
            ButlerSectionHeader(
                title: "Meeting notes, closed out.",
                subtitle: "Turn a local note into a grounded project update. Butler will show the plan and every field change before anything is written."
            )

            ButlerCard {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.s4) {
                    HStack(spacing: DesignTokens.Spacing.s3) {
                        Image(systemName: "doc.text")
                            .font(ButlerStyle.heading)
                            .foregroundStyle(ButlerStyle.accent)
                            .frame(width: DesignTokens.Size.controlHeight, height: DesignTokens.Size.controlHeight)
                            .background(ButlerStyle.accent.opacity(0.1))
                            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous))
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                            Text(sourceTitle).font(ButlerStyle.title).lineLimit(1)
                            Text("Markdown note · Explicitly selected")
                                .font(ButlerStyle.caption)
                                .foregroundStyle(ButlerStyle.textSecondary)
                        }
                        Spacer()
                        ButlerIconButton(
                            systemName: "folder",
                            label: "Authorize a notes folder",
                            action: viewModel.pickNotesFolder
                        )
                        Button("Open note…") { viewModel.loadNoteFile() }
                            .butlerButton(.secondary)
                    }

                    Divider().overlay(ButlerStyle.line)

                    TextEditor(text: $viewModel.rawNoteText)
                        .font(ButlerStyle.mono)
                        .foregroundStyle(ButlerStyle.textPrimary)
                        .scrollContentBackground(.hidden)
                        .background(Color.clear)
                        .frame(minHeight: 260)
                        .accessibilityLabel("Meeting note source")

                    HStack {
                        Label("\(lineCount) lines", systemImage: "text.alignleft")
                            .font(ButlerStyle.caption)
                            .foregroundStyle(ButlerStyle.textSecondary)
                        Spacer()
                        Text(sourceTitle == viewModel.sourceRef ? "Fixture source" : viewModel.sourceRef)
                            .font(ButlerStyle.caption)
                            .foregroundStyle(ButlerStyle.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(viewModel.sourceRef)
                    }
                }
            }

            HStack(spacing: DesignTokens.Spacing.s3) {
                Label("Read-only until you approve", systemImage: "hand.raised")
                    .font(ButlerStyle.caption)
                    .foregroundStyle(ButlerStyle.textSecondary)
                    .help("Preparing a plan does not write to your Projects database")
                Spacer()
                ButlerAsyncButton(title: "Continue to plan", systemName: "arrow.right", variant: .primary) {
                    await viewModel.preparePlan()
                }
                .disabled(viewModel.rawNoteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .animation(reduceMotion ? nil : ButlerStyle.animation(DesignTokens.Motion.base), value: viewModel.selectedTab)
    }

    private var proposalView: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s5) {
            HStack(alignment: .top) {
                ButlerSectionHeader(
                    title: "A plan you can inspect.",
                    subtitle: "Reorder or remove steps. Preparing the update reads your note and the live database schema; it does not write a record."
                )
                Spacer()
                ButlerStatusPill(
                    title: "\(viewModel.planSteps.count) steps",
                    systemName: "point.3.connected.trianglepath.dotted",
                    tone: .neutral
                )
            }

            ButlerCard(padding: DesignTokens.Spacing.s2) {
                List {
                    ForEach(Array(viewModel.planSteps.enumerated()), id: \.element.id) { index, step in
                        HStack(alignment: .top, spacing: DesignTokens.Spacing.s3) {
                            Text(String(format: "%02d", index + 1))
                                .font(ButlerStyle.mono)
                                .foregroundStyle(ButlerStyle.accent)
                                .frame(width: DesignTokens.Size.controlHeight, height: DesignTokens.Size.controlHeight)
                                .background(ButlerStyle.accent.opacity(0.08))
                                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.sm, style: .continuous))
                            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                                Text(step.tool).font(ButlerStyle.mono.weight(.semibold))
                                Text(step.purpose)
                                    .font(ButlerStyle.body)
                                    .foregroundStyle(ButlerStyle.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: DesignTokens.Spacing.s3)
                            ButlerStatusPill(
                                title: step.approvalRequired ? "Approval" : "Read only",
                                systemName: step.approvalRequired ? "hand.raised" : "eye",
                                tone: step.approvalRequired ? .warning : .neutral
                            )
                        }
                        .padding(.vertical, DesignTokens.Spacing.s2)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(
                            top: DesignTokens.Spacing.s1,
                            leading: DesignTokens.Spacing.s2,
                            bottom: DesignTokens.Spacing.s1,
                            trailing: DesignTokens.Spacing.s2
                        ))
                    }
                    .onMove { from, to in
                        viewModel.planSteps.move(fromOffsets: from, toOffset: to)
                    }
                    .onDelete { offsets in
                        viewModel.planSteps.remove(atOffsets: offsets)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .frame(minHeight: DesignTokens.Size.consoleMinHeight / 2)
            }

            HStack {
                Button("Save workflow") {
                    Task { await viewModel.saveCurrentAsWorkflow() }
                }
                .butlerButton(.secondary)
                .help("Save this inspected plan to your local workflow library")
                Spacer()
                Button("Back") { viewModel.selectedTab = .capture }
                    .butlerButton(.ghost)
                ButlerAsyncButton(title: "Prepare project update", systemName: "wand.and.stars", variant: .primary) {
                    await viewModel.runReadStepsAndBuildDiff()
                }
                .disabled(viewModel.planSteps.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var sourceTitle: String {
        if viewModel.sourceRef.hasPrefix("fixture://") {
            return String(viewModel.sourceRef.dropFirst("fixture://".count))
        }
        return URL(string: viewModel.sourceRef)?.lastPathComponent
            ?? (viewModel.sourceRef as NSString).lastPathComponent
    }

    private var lineCount: Int {
        viewModel.rawNoteText.split(separator: "\n", omittingEmptySubsequences: false).count
    }
}

private struct WorkflowStepper: View {
    let selectedTab: ButlerConsoleViewModel.ConsoleTab
    let onSelect: (ButlerConsoleViewModel.ConsoleTab) -> Void

    private let steps: [(tab: ButlerConsoleViewModel.ConsoleTab, title: String, systemName: String)] = [
        (.capture, "Source", "doc.text"),
        (.proposal, "Plan", "point.3.connected.trianglepath.dotted"),
        (.review, "Review", "checkmark.shield")
    ]

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.s2) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                Button {
                    onSelect(step.tab)
                } label: {
                    HStack(spacing: DesignTokens.Spacing.s2) {
                        Image(systemName: isComplete(index) ? "checkmark.circle.fill" : step.systemName)
                            .foregroundStyle(isCurrent(step.tab) || isComplete(index) ? ButlerStyle.accent : ButlerStyle.textSecondary)
                        Text(step.title).font(ButlerStyle.label)
                    }
                    .foregroundStyle(isCurrent(step.tab) ? ButlerStyle.textPrimary : ButlerStyle.textSecondary)
                    .padding(.horizontal, DesignTokens.Spacing.s3)
                    .frame(minHeight: DesignTokens.Size.controlHeight)
                    .background(
                        Capsule().fill(isCurrent(step.tab) ? ButlerStyle.accent.opacity(0.12) : Color.clear)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isCurrent(step.tab) ? .isSelected : [])
                if index < steps.count - 1 {
                    Rectangle()
                        .fill(isComplete(index) ? ButlerStyle.accent.opacity(0.45) : ButlerStyle.line)
                        .frame(width: DesignTokens.Spacing.s5, height: 1)
                        .accessibilityHidden(true)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func isCurrent(_ tab: ButlerConsoleViewModel.ConsoleTab) -> Bool {
        selectedTab == tab
    }

    private func isComplete(_ index: Int) -> Bool {
        guard let selectedIndex = steps.firstIndex(where: { $0.tab == selectedTab }) else { return false }
        return index < selectedIndex
    }
}
