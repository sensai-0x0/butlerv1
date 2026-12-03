import ButlerCore
import ButlerIntelligenceHost
import LocalAuthentication
import SwiftUI

/// Changes the Supervisor proposes, waiting for the person (S7): the explicit choice before anything happens.
struct SupervisorReviewCard: View {
    @ObservedObject var governor: SupervisorGovernor
    /// In governed mode a breach can undo an approved change without asking again; the sheet says so.
    var governed = false
    @State private var reviewing: SupervisorProposalDetail?
    @State private var message: String?

    var body: some View {
        ButlerCard {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
                SettingsHeading(title: ButlerCopy.supervisorReviewHeading, systemName: "checkmark.shield")
                if governor.reviewAsked {
                    Label(ButlerCopy.supervisorReviewAsked, systemImage: "bell.badge")
                        .font(ButlerStyle.caption)
                        .foregroundStyle(ButlerStyle.accent)
                        .accessibilityAddTraits(.updatesFrequently)
                }
                if governor.pending.isEmpty {
                    Text(ButlerCopy.supervisorReviewEmpty).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                }
                ForEach(governor.pending) { proposal in
                    HStack {
                        Text(proposal.title).font(ButlerStyle.body)
                        Spacer()
                        ButlerAsyncButton(title: ButlerCopy.supervisorReviewButton) {
                            do { reviewing = try await governor.detail(proposal.id) } catch {
                                message = SupervisorDecisionError.describe(error)
                            }
                        }
                    }
                }
                if governor.active != nil {
                    Divider().overlay(ButlerStyle.line)
                    HStack {
                        Text(governor.hasUnreportedRollback ? ButlerCopy.supervisorUndoneWhileOff
                             : ButlerCopy.supervisorActiveChange).font(ButlerStyle.caption)
                        Spacer()
                        ButlerAsyncButton(title: ButlerCopy.supervisorRollBack, variant: .destructive) {
                            do { try await governor.rollBack(trigger: "manual") } catch {
                                message = SupervisorDecisionError.describe(error)
                            }
                        }
                    }
                }
                if let message {
                    Text(message).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.danger)
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
        }
        .task { await governor.refresh() }
        .sheet(item: $reviewing) { detail in
            SupervisorReviewSheet(detail: detail, governed: governed) { decision in
                do {
                    try await governor.decide(detail, decision: decision)
                    return .done
                } catch where SupervisorDecisionError.isCancelled(error) {
                    return .cancelled
                } catch {
                    await governor.refresh()  // a stale or refused proposal leaves the list
                    return .failed(SupervisorDecisionError.describe(error))
                }
            }
        }
    }
}

/// Every failure in plain words with a next step; never a raw error or the Supervisor's own text.
enum SupervisorDecisionError {
    static func isCancelled(_ error: Error) -> Bool {
        guard let code = (error as? LAError)?.code else { return false }
        return [.userCancel, .systemCancel, .appCancel].contains(code)
    }

    static func describe(_ error: Error) -> String {
        switch error {
        case SupervisorGovernor.Failure.noPassingExperiment: ButlerCopy.supervisorSheetNoExperiment
        case SupervisorGovernor.Failure.notAwaitingApproval: ButlerCopy.supervisorErrorStale
        case SupervisorGovernor.Failure.repoProposal: ButlerCopy.supervisorErrorRepo
        case SupervisorGovernor.Failure.noApprovalKey: ButlerCopy.supervisorErrorNoKey
        case SupervisorGovernor.Failure.notConnected: ButlerCopy.supervisorErrorNotConnected
        case SupervisorGovernor.Failure.authenticationUnavailable: ButlerCopy.supervisorErrorAuthUnavailable
        case SupervisorGovernor.Failure.nothingToRollBack: ButlerCopy.supervisorErrorNothingToUndo
        case SupervisorGovernor.Failure.runtimeNotReady: ButlerCopy.supervisorErrorRuntimeNotReady
        case SupervisorGovernor.Failure.draftedForAnotherSetup: ButlerCopy.supervisorErrorDraftedElsewhere
        case SupervisorGovernor.Failure.candidateDoesNotMatch: ButlerCopy.supervisorErrorCandidate
        case SupervisorGovernor.Failure.outsideItsScope: ButlerCopy.supervisorErrorOutsideScope
        case SupervisorGovernor.Failure.recordRefused, SupervisorClientError.refused: ButlerCopy.supervisorErrorRefused
        case is LAError: ButlerCopy.supervisorErrorAuthUnavailable
        default: ButlerCopy.supervisorErrorGeneric
        }
    }

    static func evidence(_ status: String) -> String {
        switch status {
        case "observed": ButlerCopy.supervisorEvidenceObserved
        case "inferred": ButlerCopy.supervisorEvidenceInferred
        case "verified": ButlerCopy.supervisorEvidenceVerified
        default: ButlerCopy.supervisorEvidenceHypothesis
        }
    }

    static func finding(_ status: String) -> String? {
        switch status {
        case "substantiated": ButlerCopy.supervisorFindingSubstantiated
        case "identified": ButlerCopy.supervisorFindingIdentified
        default: nil
        }
    }
}

extension SupervisorProposalDetail: Identifiable {}

/// Everything the person needs to decide, with uncertainty visible (P7.1). It stays open while Touch ID and the
/// promotion run; it closes only on success or "Not now", and shows any failure in place.
struct SupervisorReviewSheet: View {
    enum Outcome: Equatable { case done, cancelled, failed(String) }

    let detail: SupervisorProposalDetail
    var governed = false
    let decide: (String) async -> Outcome
    @Environment(\.dismiss) private var dismiss
    @State private var failure: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s4) {
                Text(detail.title).font(ButlerStyle.title).accessibilityAddTraits(.isHeader)
                section(ButlerCopy.supervisorSheetProblem) { Text(detail.problem) }
                section(ButlerCopy.supervisorSheetChange) {
                    ForEach(Array(detail.changes.enumerated()), id: \.offset) { _, change in
                        Text("\(change.op) \(change.path) \(change.value)").font(ButlerStyle.caption)
                            .foregroundStyle(ButlerStyle.textSecondary)
                    }
                }
                if !detail.benefits.isEmpty {
                    section(ButlerCopy.supervisorSheetBenefits) { ForEach(detail.benefits, id: \.self) { Text($0) } }
                }
                section(ButlerCopy.supervisorSheetEvidence) {
                    Text(ButlerCopy.supervisorSheetConfidence(percent: String(Int(detail.confidence * 100))))
                    ForEach(Array(detail.findings.enumerated()), id: \.offset) { _, f in
                        let seen = SupervisorDecisionError.finding(f.status).map { " · \($0)" } ?? ""
                        Text("\(f.title) · \(SupervisorDecisionError.evidence(f.epistemicStatus))\(seen)")
                            .font(ButlerStyle.caption)
                    }
                }
                experiment
                section(ButlerCopy.supervisorSheetRisks) { ForEach(detail.risks, id: \.self) { Text($0) } }
                section(ButlerCopy.supervisorSheetRollback) {
                    Text(detail.rollbackPlan)
                    if governed { Text(ButlerCopy.supervisorSheetGoverned).font(ButlerStyle.caption) }
                }
                Text(ButlerCopy.supervisorApproveHint).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                if let failure {
                    Text(failure).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.danger)
                        .accessibilityAddTraits(.updatesFrequently)
                }
                HStack {
                    Button(ButlerCopy.supervisorNotNow) { dismiss() }.butlerButton(.ghost).keyboardShortcut(.cancelAction)
                    Spacer()
                    ButlerAsyncButton(title: ButlerCopy.supervisorRequestChanges) { await run("changes_requested") }
                    ButlerAsyncButton(title: ButlerCopy.supervisorReject, variant: .destructive) { await run("rejected") }
                    Spacer().frame(width: DesignTokens.Spacing.s4)
                    ButlerAsyncButton(title: ButlerCopy.supervisorApprove, systemName: "touchid", variant: .primary) {
                        await run("approved")
                    }
                    .disabled(detail.isBundle && detail.passedExperiment == nil)
                }
            }
            .padding(DesignTokens.Spacing.s5)
        }
        .frame(minWidth: 520, minHeight: 480)
    }

    @ViewBuilder private var experiment: some View {
        section(ButlerCopy.supervisorSheetExperiment) {
            if let run = detail.passedExperiment {
                if run.cases > 0 { Text(ButlerCopy.supervisorSheetCases(count: String(run.cases))) }
                ForEach(run.metrics, id: \.name) { m in
                    Text("\(m.name): \(m.baseline, specifier: "%.2f") → \(m.candidate, specifier: "%.2f")")
                        .font(ButlerStyle.caption)
                }
                if !run.regressions.isEmpty {
                    Text(ButlerCopy.supervisorSheetRegressions).font(ButlerStyle.label).foregroundStyle(ButlerStyle.danger)
                    ForEach(run.regressions, id: \.self) { Text($0).foregroundStyle(ButlerStyle.danger) }
                }
            } else if detail.isBundle {
                Text(ButlerCopy.supervisorSheetNoExperiment).foregroundStyle(ButlerStyle.danger)
            }
        }
    }

    private func run(_ decision: String) async {
        failure = nil
        switch await decide(decision) {
        case .done: dismiss()
        case .cancelled: break  // Touch ID cancelled: back to the sheet, nothing to explain
        case .failed(let text): failure = text
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
            Text(title).font(ButlerStyle.label).foregroundStyle(ButlerStyle.textSecondary).accessibilityAddTraits(.isHeader)
            content().font(ButlerStyle.body).fixedSize(horizontal: false, vertical: true)
        }
    }
}
