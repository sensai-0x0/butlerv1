import AppKit
import ButlerCore
import Foundation
import SwiftUI

/// Library section: saved workflows and project records.
struct LibrarySection: View {
    enum Mode: String, CaseIterable, Identifiable {
        case workflows = "Workflows"
        case projects = "Projects"
        case blueprints = "Blueprints"
        var id: String { rawValue }
    }

    @ObservedObject var viewModel: ButlerConsoleViewModel
    @State private var libraryMode: Mode = .workflows
    /// Starting a goal from a blueprint opens it in the Goals section.
    var onStartGoal: (GoalBlueprint) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s5) {
            HStack(alignment: .top) {
                ButlerSectionHeader(
                    title: "Your working memory.",
                    subtitle: "Saved workflows and project records, stored locally and available for inspection or rollback."
                )
                Spacer()
                Picker("Library content", selection: $libraryMode) {
                    ForEach(Mode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .fixedSize()
            }

            switch libraryMode {
            case .workflows:
                if viewModel.savedWorkflows.isEmpty {
                    ButlerEmptyState(
                        systemName: "square.stack.3d.up",
                        title: "No saved workflows yet",
                        message: "Inspect a plan and choose Save workflow. It will stay here, on this Mac, until you forget it."
                    )
                } else {
                    ButlerCard {
                        VStack(spacing: 0) {
                            ForEach(viewModel.savedWorkflows) { workflow in
                                HStack(spacing: DesignTokens.Spacing.s3) {
                                    Image(systemName: "arrow.triangle.branch")
                                        .foregroundStyle(ButlerStyle.accent)
                                        .frame(width: DesignTokens.Size.controlHeight)
                                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                                        Text(workflow.name).font(ButlerStyle.title)
                                        Text("v\(workflow.version) · \(workflow.steps.count) steps · \(workflow.usageCount) runs · \(workflow.createdFrom.rawValue)")
                                            .font(ButlerStyle.caption)
                                            .foregroundStyle(ButlerStyle.textSecondary)
                                    }
                                    Spacer()
                                    Button("Edit") { viewModel.editReflectionWorkflow(workflow) }
                                        .help("Open this workflow in Active Reflection; saving makes a new version")
                                    Button("Forget") {
                                        Task { await viewModel.deleteSavedWorkflow(id: workflow.workflowID) }
                                    }
                                    .butlerButton(.ghost)
                                    .help("Remove this saved workflow from local storage")
                                }
                                .padding(.vertical, DesignTokens.Spacing.s3)
                                if workflow.id != viewModel.savedWorkflows.last?.id {
                                    Divider().overlay(ButlerStyle.line)
                                }
                            }
                        }
                    }
                }
            case .projects:
                if viewModel.projectRecords.isEmpty {
                    ButlerEmptyState(
                        systemName: "tablecells",
                        title: "No project records yet",
                        message: "Approved project updates will appear here with their current status and rollback controls."
                    )
                } else {
                    ButlerCard {
                        VStack(spacing: 0) {
                            ForEach(viewModel.projectRecords) { record in
                                VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
                                    HStack {
                                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                                            Text(record.project).font(ButlerStyle.title)
                                            Text("Owner: \(record.owner ?? "Unassigned") · Due: \(record.dueDate ?? "Not set")")
                                                .font(ButlerStyle.caption)
                                                .foregroundStyle(ButlerStyle.textSecondary)
                                        }
                                        Spacer()
                                        ButlerStatusPill(title: record.status, systemName: "circle.fill", tone: .active)
                                        if let id = record.recordID {
                                            ButlerIconButton(systemName: "arrow.uturn.backward", label: "Rollback last write to \(record.project)") {
                                                Task { await viewModel.rollbackProjectRecord(id: id) }
                                            }
                                        }
                                    }
                                    if let actions = record.actionItems, !actions.isEmpty {
                                        Text(actions.joined(separator: " · "))
                                            .font(ButlerStyle.body)
                                            .foregroundStyle(ButlerStyle.textSecondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                .padding(.vertical, DesignTokens.Spacing.s3)
                                if record.id != viewModel.projectRecords.last?.id {
                                    Divider().overlay(ButlerStyle.line)
                                }
                            }
                        }
                    }
                }
            case .blueprints:
                // Reusable goal definitions live here; goals made from them live in Goals (G6.2).
                BlueprintList(blueprints: viewModel.goals.blueprints, onStart: onStartGoal)
            }
        }
    }
}
