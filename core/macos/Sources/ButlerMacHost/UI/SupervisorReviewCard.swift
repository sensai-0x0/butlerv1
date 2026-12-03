import ButlerCore
import ButlerIntelligenceHost
import SwiftUI

/// Changes the Supervisor proposes, waiting for the person (S7): the explicit choice before anything happens.
struct SupervisorReviewCard: View {
    @ObservedObject var governor: SupervisorGovernor
    @State private var reviewing: SupervisorProposalDetail?
    @State private var message: String?

    var body: some View {
        ButlerCard {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
                SettingsHeading(title: ButlerCopy.supervisorReviewHeading, systemName: "checkmark.shield")
                if governor.pending.isEmpty {
                    Text(ButlerCopy.supervisorReviewEmpty).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                }
                ForEach(governor.pending) { proposal in
                    HStack {
                        Text(proposal.title).font(ButlerStyle.body)
                        Spacer()
                        ButlerAsyncButton(title: ButlerCopy.supervisorReviewButton) {
                            do { reviewing = try await governor.detail(proposal.id) } catch { message = describe(error) }
                        }
                    }
                }
                if governor.active != nil {
                    Divider().overlay(ButlerStyle.line)
                    HStack {
                        Text(ButlerCopy.supervisorActiveChange).font(ButlerStyle.caption)
                        Spacer()
                        ButlerAsyncButton(title: ButlerCopy.supervisorRollBack, variant: .destructive) {
                            do { try await governor.rollBack(trigger: "manual") } catch { message = describe(error) }
                        }
                    }
                }
                if let message {
                    Text(message).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.danger).accessibilityLabel(message)
                }
            }
        }
        .task { await governor.refresh() }
        .sheet(item: $reviewing) { detail in
            SupervisorReviewSheet(detail: detail) { decision in
                reviewing = nil
                do { try await governor.decide(detail, decision: decision) } catch { message = describe(error) }
            }
        }
    }

    private func describe(_ error: Error) -> String {
        let reason: String = switch error {
        case SupervisorGovernor.Failure.noPassingExperiment: ButlerCopy.supervisorSheetNoExperiment
        case SupervisorGovernor.Failure.recordRefused(let why): why
        case SupervisorClientError.refused(_, let why): why
        default: String(describing: error)
        }
        return ButlerCopy.supervisorDecisionFailed(reason: String(reason.prefix(200)))
    }
}

extension SupervisorProposalDetail: Identifiable {}

/// Everything the person needs to decide, with uncertainty and dissent visible (P7.1).
struct SupervisorReviewSheet: View {
    let detail: SupervisorProposalDetail
    let decide: (String) async -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s4) {
                Text(detail.title).font(ButlerStyle.title)
                section(ButlerCopy.supervisorSheetProblem) { Text(detail.problem) }
                section(ButlerCopy.supervisorSheetChange) {
                    ForEach(Array(detail.changes.enumerated()), id: \.offset) { _, change in
                        Text("\(change.op) \(change.path) \(change.value)").font(.system(.caption, design: .monospaced))
                    }
                }
                section(ButlerCopy.supervisorSheetEvidence) {
                    Text("\(Int(detail.confidence * 100))%")
                    ForEach(Array(detail.findings.enumerated()), id: \.offset) { _, f in
                        Text("\(f.title) · \(f.status) · \(f.epistemicStatus)").font(ButlerStyle.caption)
                    }
                }
                section(ButlerCopy.supervisorSheetExperiment) {
                    if let run = detail.passedExperiment {
                        ForEach(run.metrics, id: \.name) { m in
                            Text("\(m.name): \(m.baseline, specifier: "%.3f") → \(m.candidate, specifier: "%.3f")")
                                .font(.system(.caption, design: .monospaced))
                        }
                    } else if detail.isBundle {
                        Text(ButlerCopy.supervisorSheetNoExperiment).foregroundStyle(ButlerStyle.danger)
                    }
                }
                section(ButlerCopy.supervisorSheetRisks) { ForEach(detail.risks, id: \.self) { Text($0) } }
                section(ButlerCopy.supervisorSheetRollback) { Text(detail.rollbackPlan) }
                Text(ButlerCopy.supervisorApproveHint).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                HStack {
                    Button(ButlerCopy.supervisorNotNow) { dismiss() }.butlerButton(.ghost).keyboardShortcut(.cancelAction)
                    Spacer()
                    ButlerAsyncButton(title: ButlerCopy.supervisorRequestChanges) { await decide("changes_requested") }
                    ButlerAsyncButton(title: ButlerCopy.supervisorReject, variant: .destructive) { await decide("rejected") }
                    ButlerAsyncButton(title: ButlerCopy.supervisorApprove, systemName: "touchid", variant: .primary) {
                        await decide("approved")
                    }
                    .disabled(detail.isBundle && detail.passedExperiment == nil)
                }
            }
            .padding(DesignTokens.Spacing.s5)
        }
        .frame(minWidth: 520, minHeight: 480)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
            Text(title).font(ButlerStyle.label).foregroundStyle(ButlerStyle.textSecondary)
            content().font(ButlerStyle.body).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
