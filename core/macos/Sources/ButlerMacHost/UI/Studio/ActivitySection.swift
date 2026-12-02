import AppKit
import ButlerCore
import Foundation
import SwiftUI

/// Activity section: the local audit timeline and what Chrome reports.
struct ActivitySection: View {
    @ObservedObject var viewModel: ButlerConsoleViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s5) {
            HStack(alignment: .top) {
                ButlerSectionHeader(
                    title: "Every decision, accounted for.",
                    subtitle: "A local record of plans, approvals, rejections, permission changes, and rollbacks."
                )
                Spacer()
                ButlerStatusPill(
                    title: "\(viewModel.auditEvents.count) events",
                    systemName: "list.bullet",
                    tone: .neutral
                )
            }

            chromeActivityCard

            if viewModel.auditEvents.isEmpty {
                ButlerEmptyState(
                    systemName: "list.bullet.rectangle",
                    title: "No activity yet",
                    message: "Butler will record the decisions you make here without logging note contents, credentials, or page contents."
                )
            } else {
                ButlerCard {
                    VStack(spacing: 0) {
                        ForEach(Array(viewModel.auditEvents.reversed())) { event in
                            HStack(alignment: .top, spacing: DesignTokens.Spacing.s3) {
                                Image(systemName: auditIcon(event.eventType))
                                    .foregroundStyle(auditTone(event.eventType))
                                    .frame(width: DesignTokens.Size.controlHeight, height: DesignTokens.Size.controlHeight)
                                    .background(auditTone(event.eventType).opacity(0.08))
                                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.sm, style: .continuous))
                                VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                                    Text(event.eventType).font(ButlerStyle.mono.weight(.semibold))
                                    Text(event.summary)
                                        .font(ButlerStyle.body)
                                        .foregroundStyle(ButlerStyle.textSecondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: DesignTokens.Spacing.s3)
                                Text(event.timestamp)
                                    .font(ButlerStyle.caption)
                                    .foregroundStyle(ButlerStyle.textSecondary)
                                    .lineLimit(1)
                                    .help(event.timestamp)
                            }
                            .padding(.vertical, DesignTokens.Spacing.s3)
                        }
                    }
                }
            }
        }
    }

    /// What Chrome reports over `activity_sync`: recent runs, named when the recognizer is sure.
    /// Held in memory only; shows nothing while Butler is paused in Chrome.
    @ViewBuilder private var chromeActivityCard: some View {
        if let activity = viewModel.chromeActivity, !activity.runs.isEmpty {
            ButlerCard {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.s2) {
                    HStack {
                        Text("In Chrome now").font(ButlerStyle.heading)
                        Spacer()
                        if activity.mode == .building {
                            ButlerStatusPill(title: "Building, \(activity.recordingSteps) steps", systemName: "record.circle", tone: .neutral)
                        }
                    }
                    ForEach(activity.runs) { run in
                        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.s3) {
                            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                                Text(run.workflow?.name ?? "Not a workflow yet")
                                    .font(ButlerStyle.body.weight(run.workflow == nil ? .regular : .semibold))
                                    .foregroundStyle(run.workflow == nil ? ButlerStyle.textSecondary : ButlerStyle.textPrimary)
                                Text(run.sites.joined(separator: ", "))
                                    .font(ButlerStyle.caption)
                                    .foregroundStyle(ButlerStyle.textSecondary)
                            }
                            Spacer()
                            Text(run.live ? "Now" : chromeRunAge(run.endedAt))
                                .font(ButlerStyle.caption)
                                .foregroundStyle(ButlerStyle.textSecondary)
                                .monospacedDigit()
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private func chromeRunAge(_ endedAtMs: Int64) -> String {
        let minutes = max(0, (Int64(Date().timeIntervalSince1970 * 1000) - endedAtMs) / 60_000)
        if minutes < 1 { return "Just now" }
        return minutes < 60 ? "\(minutes) min ago" : "\(minutes / 60) h ago"
    }

    private func auditIcon(_ eventType: String) -> String {
        if eventType.contains("approval") { return "checkmark.shield" }
        if eventType.contains("permission") || eventType.contains("consent") { return "lock.shield" }
        if eventType.contains("rollback") { return "arrow.uturn.backward" }
        if eventType.contains("workflow") || eventType.contains("plan") { return "arrow.triangle.branch" }
        return "circle"
    }

    private func auditTone(_ eventType: String) -> Color {
        if eventType.contains("rejected") || eventType.contains("failed") { return ButlerStyle.danger }
        if eventType.contains("consent") || eventType.contains("paused") { return ButlerStyle.warning }
        if eventType.contains("approved") || eventType.contains("rollback") { return ButlerStyle.success }
        return ButlerStyle.accent
    }
}
