import AppKit
import ButlerCore
import Foundation
import SwiftUI

/// The full Butler studio. The underlying workflow and approval model is unchanged; this view
/// turns its implementation stages into a calm, task-led macOS experience.
public struct ButlerConsoleView: View {
    private enum Section: Equatable {
        case workflow
        case library
        case activity
        case settings
    }

    private enum LibraryMode: String, CaseIterable, Identifiable {
        case workflows = "Workflows"
        case projects = "Projects"
        var id: String { rawValue }
    }

    @ObservedObject public var viewModel: ButlerConsoleViewModel

    @State private var section: Section = .workflow
    @State private var libraryMode: LibraryMode = .workflows
    @State private var citationsExpanded = false
    @State private var advancedConnectionExpanded = false
    @State private var confirmingHistoryDeletion = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(viewModel: ButlerConsoleViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider().overlay(ButlerStyle.line)
            VStack(spacing: 0) {
                topBar
                Divider().overlay(ButlerStyle.line)
                ScrollView {
                    content
                        .animation(reduceMotion ? nil : ButlerStyle.animation(DesignTokens.Motion.base), value: section)
                        .animation(reduceMotion ? nil : ButlerStyle.animation(DesignTokens.Motion.base), value: viewModel.selectedTab)
                        .padding(.horizontal, DesignTokens.Spacing.s6)
                        .padding(.vertical, DesignTokens.Spacing.s5)
                        .frame(maxWidth: DesignTokens.Size.contentMaxWidth, alignment: .leading)
                        .frame(maxWidth: .infinity)
                }
                .background(ButlerStyle.surface)
                Divider().overlay(ButlerStyle.line)
                statusBar
            }
        }
        .frame(
            minWidth: DesignTokens.Size.consoleMinWidth,
            minHeight: DesignTokens.Size.consoleMinHeight
        )
        .background(ButlerStyle.surface)
        .onChange(of: viewModel.selectedTab) { _, tab in
            if tab == .capture || tab == .proposal || tab == .review {
                section = .workflow
            }
        }
        .confirmationDialog(
            "Forget all inferred history?",
            isPresented: $confirmingHistoryDeletion,
            titleVisibility: .visible
        ) {
            Button("Forget History", role: .destructive) {
                Task { await viewModel.forgetAllHistory() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes locally learned patterns and turns off local learning. Saved workflows are kept.")
        }
    }

    // MARK: - Navigation

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s2) {
            HStack(spacing: DesignTokens.Spacing.s3) {
                if let logo = BrandAssets.logo() {
                    Image(nsImage: logo)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 28, height: 28)
                        .accessibilityHidden(true)
                } else {
                    EnsoGlyph(size: 24)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text("Butler").font(ButlerStyle.heading)
                    Text("WORKFLOW STUDIO")
                        .font(ButlerStyle.caption.weight(.medium))
                        .foregroundStyle(ButlerStyle.textSecondary)
                        .tracking(1.2)
                }
            }
            .padding(.horizontal, DesignTokens.Spacing.s4)
            .padding(.top, DesignTokens.Spacing.s5)
            .padding(.bottom, DesignTokens.Spacing.s5)

            Text("WORKSPACE")
                .font(ButlerStyle.caption.weight(.semibold))
                .foregroundStyle(ButlerStyle.textSecondary)
                .tracking(1)
                .padding(.horizontal, DesignTokens.Spacing.s4)

            ButlerSidebarItem(
                title: "Workflow",
                systemName: "sparkles.rectangle.stack",
                isSelected: section == .workflow,
                badge: viewModel.activeCandidate == nil ? nil : "1"
            ) {
                section = .workflow
                if viewModel.selectedTab == .library || viewModel.selectedTab == .audit {
                    viewModel.selectedTab = .capture
                }
            }
            ButlerSidebarItem(
                title: "Library",
                systemName: "square.stack.3d.up",
                isSelected: section == .library
            ) {
                section = .library
                viewModel.selectedTab = .library
            }
            ButlerSidebarItem(
                title: "Activity",
                systemName: "list.bullet.rectangle",
                isSelected: section == .activity,
                badge: viewModel.auditEvents.isEmpty ? nil : String(viewModel.auditEvents.count)
            ) {
                section = .activity
                viewModel.selectedTab = .audit
            }

            Text("SYSTEM")
                .font(ButlerStyle.caption.weight(.semibold))
                .foregroundStyle(ButlerStyle.textSecondary)
                .tracking(1)
                .padding(.horizontal, DesignTokens.Spacing.s4)
                .padding(.top, DesignTokens.Spacing.s4)

            ButlerSidebarItem(
                title: "Settings",
                systemName: "slider.horizontal.3",
                isSelected: section == .settings
            ) {
                section = .settings
                viewModel.selectedTab = .audit
            }

            Spacer()

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s2) {
                Label("Local by default", systemImage: "lock.shield")
                    .font(ButlerStyle.label)
                    .foregroundStyle(ButlerStyle.accent)
                Text("Your notes, routines, and approvals stay on this Mac.")
                    .font(ButlerStyle.caption)
                    .foregroundStyle(ButlerStyle.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(DesignTokens.Spacing.s3)
            .background(ButlerStyle.accent.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous))
            .padding(DesignTokens.Spacing.s3)
        }
        .frame(width: DesignTokens.Size.sidebarWidth)
        .background(ButlerStyle.raised.opacity(0.55))
    }

    private var topBar: some View {
        HStack(spacing: DesignTokens.Spacing.s3) {
            Text(breadcrumb)
                .font(ButlerStyle.label)
                .foregroundStyle(ButlerStyle.textSecondary)
            Spacer()
            if viewModel.activeCandidate != nil {
                ButlerStatusPill(title: "1 suggestion", systemName: "sparkle", tone: .active)
            }
            ButlerStatusPill(
                title: viewModel.bridgeListening ? "Chrome connected" : "Chrome idle",
                systemName: viewModel.bridgeListening ? "link" : "link.slash",
                tone: viewModel.bridgeListening ? .success : .neutral
            )
            Button {
                Task { await viewModel.setButlerEnabled(!viewModel.butlerEnabled) }
            } label: {
                Label(
                    viewModel.butlerEnabled ? "Pause" : "Resume",
                    systemImage: viewModel.butlerEnabled ? "pause" : "play"
                )
            }
            .butlerButton(.ghost)
            .help(viewModel.butlerEnabled ? "Pause all Butler suggestions and learning" : "Resume Butler")
        }
        .padding(.horizontal, DesignTokens.Spacing.s5)
        .frame(minHeight: DesignTokens.Size.controlHeight + DesignTokens.Spacing.s4)
        .background(ButlerStyle.surface)
    }

    private var breadcrumb: String {
        switch section {
        case .workflow:
            switch viewModel.selectedTab {
            case .capture: "Workflow / Source"
            case .proposal: "Workflow / Plan"
            case .review: "Workflow / Review"
            default: "Workflow"
            }
        case .library: "Library"
        case .activity: "Activity / Local audit"
        case .settings: "Settings"
        }
    }

    // MARK: - Content

    @ViewBuilder private var content: some View {
        switch section {
        case .workflow:
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s5) {
                WorkflowStepper(selectedTab: viewModel.selectedTab) { tab in
                    viewModel.selectedTab = tab
                }
                workflowContent
            }
        case .library:
            libraryView
        case .activity:
            activityView
        case .settings:
            settingsView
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
            reviewView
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

    @ViewBuilder private var reviewView: some View {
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

    // MARK: - Library

    private var libraryView: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s5) {
            HStack(alignment: .top) {
                ButlerSectionHeader(
                    title: "Your working memory.",
                    subtitle: "Saved workflows and project records, stored locally and available for inspection or rollback."
                )
                Spacer()
                Picker("Library content", selection: $libraryMode) {
                    ForEach(LibraryMode.allCases) { mode in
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
            }
        }
    }

    // MARK: - Activity

    private var activityView: some View {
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

    // MARK: - Settings

    private var settingsView: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s5) {
            ButlerSectionHeader(
                title: "Quiet, by your rules.",
                subtitle: "Control observation, local learning, credentials, and the Chrome connection. Changes take effect across connected browsers."
            )

            ButlerCard {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.s4) {
                    SettingsHeading(title: "Butler", systemName: "switch.2")
                    HStack {
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                            Text(viewModel.butlerEnabled ? "Suggestions are on" : "Butler is paused")
                                .font(ButlerStyle.title)
                            Text("Pausing stops suggestions and learning everywhere.")
                                .font(ButlerStyle.caption)
                                .foregroundStyle(ButlerStyle.textSecondary)
                        }
                        Spacer()
                        Button(viewModel.butlerEnabled ? "Pause Butler" : "Resume Butler") {
                            Task { await viewModel.setButlerEnabled(!viewModel.butlerEnabled) }
                        }
                        .butlerButton(viewModel.butlerEnabled ? .secondary : .primary)
                    }
                    Divider().overlay(ButlerStyle.line)
                    Toggle(isOn: Binding(
                        get: { viewModel.learningEnabled },
                        set: { next in Task { await viewModel.setLearningOptIn(next) } }
                    )) {
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                            Text("Local learning").font(ButlerStyle.title)
                            Text("Learn routines only with your consent. Turning this off forgets inferred history.")
                                .font(ButlerStyle.caption)
                                .foregroundStyle(ButlerStyle.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .toggleStyle(.switch)
                    .disabled(!viewModel.butlerEnabled)
                    HStack {
                        Label("Consent generation \(viewModel.consentGeneration)", systemImage: "number")
                            .font(ButlerStyle.caption)
                            .foregroundStyle(ButlerStyle.textSecondary)
                            .help("Changes whenever learning consent is revoked")
                        Spacer()
                        Button("Forget inferred history…", role: .destructive) {
                            confirmingHistoryDeletion = true
                        }
                        .butlerButton(.destructive)
                        .disabled(viewModel.auditEvents.isEmpty && !viewModel.learningEnabled)
                    }
                }
            }

            ButlerCard {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.s4) {
                    SettingsHeading(title: "Model access", systemName: "key")
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                            Text(viewModel.hasGeminiCredential ? "Gemini credential saved" : "On-device fixture model active")
                                .font(ButlerStyle.title)
                            Text("Credentials are stored in your non-synced macOS Keychain.")
                                .font(ButlerStyle.caption)
                                .foregroundStyle(ButlerStyle.textSecondary)
                        }
                        Spacer()
                        ButlerStatusPill(
                            title: viewModel.hasGeminiCredential ? "Keychain" : "Local",
                            systemName: "lock",
                            tone: .success
                        )
                    }
                    HStack {
                        SecureField("Add a Gemini API key", text: $viewModel.geminiInput)
                            .textFieldStyle(.roundedBorder)
                            .font(ButlerStyle.body)
                            .accessibilityLabel("Gemini API key")
                        ButlerAsyncButton(title: "Save in Keychain", systemName: "key", variant: .secondary) {
                            await viewModel.saveGeminiCredential()
                        }
                        .disabled(viewModel.geminiInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }

            ButlerCard {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.s4) {
                    SettingsHeading(title: "Chrome connection", systemName: "link")
                    HStack {
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                            Text(viewModel.nativeMessagingStatus)
                                .font(ButlerStyle.body)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("Native Messaging · local Unix socket · no open network port")
                                .font(ButlerStyle.caption)
                                .foregroundStyle(ButlerStyle.textSecondary)
                        }
                        Spacer()
                        ButlerStatusPill(
                            title: viewModel.bridgeListening ? "Listening" : "Idle",
                            systemName: viewModel.bridgeListening ? "checkmark.circle" : "moon",
                            tone: viewModel.bridgeListening ? .success : .neutral
                        )
                    }
                    DisclosureGroup("Advanced connection details", isExpanded: $advancedConnectionExpanded) {
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
                            TextField("Additional Chrome extension ID", text: $viewModel.chromeExtensionID)
                                .textFieldStyle(.roundedBorder)
                                .font(ButlerStyle.mono)
                                .help("Only needed for an additional development extension ID")
                            HStack {
                                Label("\(viewModel.authorizedFolders.count) authorized folders · \(viewModel.registry.toolsByName.count) registered tools", systemImage: "checklist")
                                    .font(ButlerStyle.caption)
                                    .foregroundStyle(ButlerStyle.textSecondary)
                                Spacer()
                                ButlerAsyncButton(title: "Repair connection", systemName: "wrench.and.screwdriver", variant: .secondary) {
                                    await viewModel.syncNativeMessagingHosts()
                                }
                            }
                        }
                        .padding(.top, DesignTokens.Spacing.s2)
                    }
                    .font(ButlerStyle.label)
                }
            }
        }
    }

    private var statusBar: some View {
        HStack(spacing: DesignTokens.Spacing.s2) {
            Circle()
                .fill(viewModel.butlerEnabled ? ButlerStyle.success : ButlerStyle.warning)
                .frame(width: DesignTokens.Spacing.s2, height: DesignTokens.Spacing.s2)
                .accessibilityHidden(true)
            Text(viewModel.statusBanner)
                .font(ButlerStyle.caption)
                .foregroundStyle(ButlerStyle.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(viewModel.statusBanner)
            Spacer()
            Text("0 unapproved writes")
                .font(ButlerStyle.caption.monospacedDigit())
                .foregroundStyle(ButlerStyle.textSecondary)
        }
        .padding(.horizontal, DesignTokens.Spacing.s5)
        .frame(minHeight: DesignTokens.Size.controlHeight)
        .background(ButlerStyle.surface)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Presentation helpers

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

private struct SettingsHeading: View {
    let title: String
    let systemName: String

    var body: some View {
        Label(title, systemImage: systemName)
            .font(ButlerStyle.caption.weight(.semibold))
            .foregroundStyle(ButlerStyle.textSecondary)
            .tracking(0.8)
            .textCase(.uppercase)
    }
}
