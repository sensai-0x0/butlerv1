import AppKit
import ButlerCore
import Foundation
import SwiftUI

/// Workflow review step: draft, citations, field diff, and the explicit write approval.
struct WorkflowReviewView: View {
    @ObservedObject var viewModel: ButlerConsoleViewModel
    @State private var citationsExpanded = false

    @ViewBuilder var body: some View {
        if viewModel.fieldDiffs.isEmpty {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s5) {
                ButlerSectionHeader(
                    title: "Review before anything changes.",
                    subtitle: "The draft, source citations, and field-level diff will appear here."
                )
                ButlerEmptyState(
                    systemName: "checkmark.shield",
                    title: "No update prepared yet",
                    message: "Go back to the plan and choose Prepare project update. Butler will inspect the schema before proposing any changes.",
                    actionTitle: "Back to plan"
                ) {
                    viewModel.selectedTab = .proposal
                }
            }
        } else {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s5) {
                HStack(alignment: .top) {
                    ButlerSectionHeader(
                        title: "Your call, field by field.",
                        subtitle: "Edit the proposal, verify its sources, then explicitly approve the database write. A rollback snapshot is saved first."
                    )
                    Spacer()
                    ButlerStatusPill(title: "Awaiting approval", systemName: "hand.raised", tone: .warning)
                }

                ButlerCard {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
                        Label("Draft project update", systemImage: "text.quote")
                            .font(ButlerStyle.title)
                        TextEditor(text: $viewModel.draftUpdate)
                            .font(ButlerStyle.body)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 96)
                            .accessibilityLabel("Draft project update")
                        if !viewModel.draftCritique.isEmpty {
                            Label(viewModel.draftCritique.joined(separator: " "), systemImage: "exclamationmark.triangle")
                                .font(ButlerStyle.caption)
                                .foregroundStyle(ButlerStyle.warning)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                if let extraction = viewModel.extraction {
                    DisclosureGroup(isExpanded: $citationsExpanded) {
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
                            ForEach(extraction.decisions + extraction.risks + extraction.actionItems) { fact in
                                VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                                    Text(fact.value).font(ButlerStyle.body)
                                    Label(
                                        "Line \(fact.sourceSpan.lineNumber) · \(fact.category) · “\(fact.sourceSpan.quotedText)”",
                                        systemImage: "quote.opening"
                                    )
                                    .font(ButlerStyle.caption)
                                    .foregroundStyle(ButlerStyle.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                }
                                if fact.id != (extraction.decisions + extraction.risks + extraction.actionItems).last?.id {
                                    Divider().overlay(ButlerStyle.line)
                                }
                            }
                        }
                        .padding(.top, DesignTokens.Spacing.s3)
                    } label: {
                        Label(
                            "\(extraction.decisions.count + extraction.risks.count + extraction.actionItems.count) source citations",
                            systemImage: "checkmark.circle.badge.questionmark"
                        )
                        .font(ButlerStyle.title)
                    }
                    .padding(DesignTokens.Spacing.s4)
                    .background(ButlerStyle.raised)
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.lg, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: DesignTokens.Radius.lg, style: .continuous)
                            .strokeBorder(ButlerStyle.line)
                    )
                }

                ButlerCard {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.s4) {
                        HStack {
                            Label("Projects database", systemImage: "tablecells")
                                .font(ButlerStyle.title)
                            Spacer()
                            Text("SCHEMA VERIFIED")
                                .font(ButlerStyle.caption.weight(.semibold))
                                .foregroundStyle(ButlerStyle.success)
                                .tracking(0.8)
                        }
                        ForEach($viewModel.fieldDiffs) { $diff in
                            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s2) {
                                Text(diff.field).font(ButlerStyle.label)
                                HStack(spacing: DesignTokens.Spacing.s3) {
                                    Text(diff.currentValue ?? "—")
                                        .font(ButlerStyle.body)
                                        .foregroundStyle(ButlerStyle.textSecondary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(DesignTokens.Spacing.s2)
                                        .background(ButlerStyle.textSecondary.opacity(0.05))
                                        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.sm, style: .continuous))
                                    Image(systemName: "arrow.right")
                                        .font(ButlerStyle.caption)
                                        .foregroundStyle(ButlerStyle.textSecondary)
                                        .accessibilityHidden(true)
                                    TextField("Proposed value", text: $diff.proposedValue)
                                        .textFieldStyle(.plain)
                                        .font(ButlerStyle.body)
                                        .padding(DesignTokens.Spacing.s2)
                                        .background(ButlerStyle.accent.opacity(0.06))
                                        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.sm, style: .continuous))
                                        .accessibilityLabel("Proposed \(diff.field)")
                                }
                            }
                        }
                    }
                }

                ButlerCard {
                    HStack(spacing: DesignTokens.Spacing.s4) {
                        Image(systemName: "arrow.uturn.backward.circle")
                            .font(ButlerStyle.display)
                            .foregroundStyle(ButlerStyle.accent)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                            Text("Nothing is written without this approval").font(ButlerStyle.title)
                            Text("The write is idempotent and includes a pre-write rollback snapshot.")
                                .font(ButlerStyle.caption)
                                .foregroundStyle(ButlerStyle.textSecondary)
                        }
                        Spacer()
                        Button("Reject") {
                            Task { await viewModel.rejectWrite() }
                        }
                        .butlerButton(.secondary)
                        .keyboardShortcut(.cancelAction)
                        ButlerAsyncButton(title: "Approve & write", systemName: "checkmark", variant: .primary) {
                            await viewModel.approveAndCommitWrite()
                        }
                        .keyboardShortcut(.defaultAction)
                    }
                }
            }
        }
    }
}
