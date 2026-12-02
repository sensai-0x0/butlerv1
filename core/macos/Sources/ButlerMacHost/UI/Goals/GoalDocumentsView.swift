import AppKit
import ButlerCore
import SwiftUI

/// Edits one document's sections. Each section shows its provenance; drafts can be confirmed
/// as-is or edited, and either makes a new version (guided-goals G5.2, G6.4.3).
struct DocumentEditor: View {
    @ObservedObject var goals: GoalsViewModel
    let spec: GoalBlueprint.DocumentSpec
    let document: GoalDocument?
    let editable: Bool
    @State private var drafts: [String: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s2) {
            HStack {
                Label(spec.name, systemImage: "doc.text").font(ButlerStyle.title)
                Spacer()
                if let latest = document?.latest {
                    Text("v\(latest.number)").font(ButlerStyle.caption.monospacedDigit()).foregroundStyle(ButlerStyle.textSecondary)
                }
                if editable, let unconfirmed = unconfirmedIDs, !unconfirmed.isEmpty {
                    ButlerAsyncButton(title: "Confirm all drafts", systemName: "checkmark.circle") {
                        await goals.confirm(documentID: spec.id, sectionIDs: unconfirmed)
                    }
                }
            }
            ForEach(spec.sections) { sectionSpec in section(sectionSpec) }
            changes
        }
        .padding(DesignTokens.Spacing.s3)
        .background(ButlerStyle.raised)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous))
    }

    /// Section-level changes against the approved (or previous) version (G5.2.2).
    @ViewBuilder private var changes: some View {
        if let document, let latest = document.latest, let base = DocumentVersioning.comparisonBase(document) {
            let diff = DocumentVersioning.diff(from: base, to: latest)
            if !diff.isEmpty {
                DisclosureGroup("Changes since v\(base.number)\(base.number == document.approvedVersion ? " (approved)" : "")") {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.s2) {
                        ForEach(diff, id: \.sectionID) { change in
                            Text(spec.sections.first { $0.id == change.sectionID }?.title ?? change.sectionID)
                                .font(ButlerStyle.label)
                            DiffView(segments: WordDiff.diff(change.before ?? "", change.after ?? ""))
                        }
                    }
                    .padding(.top, DesignTokens.Spacing.s2)
                }
                .font(ButlerStyle.caption)
            }
        }
    }

    private var unconfirmedIDs: Set<String>? {
        document?.latest.map { Set($0.sections.filter { !$0.provenance.isConfirmed }.map(\.id)) }
    }

    private func section(_ sectionSpec: GoalBlueprint.Section) -> some View {
        let current = document?.latest?.section(sectionSpec.id)
        let editKey = "section.\(spec.id).\(sectionSpec.id)"
        let binding = Binding(get: { drafts[sectionSpec.id] ?? current?.text ?? "" },
                              set: { newText in
                                  drafts[sectionSpec.id] = newText
                                  if newText == current?.text { goals.markSaved(editKey) } else { goals.markEdited(editKey) }
                              })
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
            HStack {
                Text(sectionSpec.title).font(ButlerStyle.label)
                Spacer()
                if let current {
                    ButlerStatusPill(title: GoalPresentation.provenance(current.provenance),
                                     systemName: current.provenance.isConfirmed ? "person.crop.circle.badge.checkmark" : "sparkles",
                                     tone: current.provenance.isConfirmed ? .success : .warning)
                }
            }
            if let guidance = sectionSpec.guidance {
                Text(guidance).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
            }
            if editable {
                TextEditor(text: binding).font(ButlerStyle.body).frame(minHeight: 64)
                    .scrollContentBackground(.hidden)
                    .accessibilityLabel("\(spec.name), \(sectionSpec.title)")
                if let edited = drafts[sectionSpec.id], edited != current?.text {
                    HStack {
                        Spacer()
                        ButlerAsyncButton(title: "Save section", systemName: "square.and.arrow.down", variant: .primary) {
                            await goals.editSection(documentID: spec.id, sectionID: sectionSpec.id, text: edited)
                            if goals.errorMessage == nil {
                                drafts[sectionSpec.id] = nil
                                goals.markSaved(editKey)
                            }
                        }
                    }
                }
            } else {
                Text(current?.text ?? "Not written yet.").font(ButlerStyle.body)
                    .foregroundStyle(current == nil ? ButlerStyle.textSecondary : ButlerStyle.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The connected document collection with status and export (spec §3 step 5, G5.5).
struct GoalDocumentsView: View {
    @ObservedObject var goals: GoalsViewModel
    let workspace: GoalWorkspace
    @State private var exporting: GoalBlueprint.DocumentSpec?

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
            Text("DOCUMENTS").font(ButlerStyle.caption.weight(.semibold)).foregroundStyle(ButlerStyle.textSecondary).tracking(1)
                .accessibilityAddTraits(.isHeader)
            ButlerCard {
                VStack(spacing: 0) {
                    ForEach(workspace.blueprint.documents) { spec in
                        let status = GoalPresentation.documentStatus(workspace.documentStatus(spec.id))
                        HStack {
                            Text(spec.name).font(ButlerStyle.body)
                            Spacer()
                            ButlerStatusPill(title: status.title, systemName: status.systemName, tone: status.tone)
                            ButlerIconButton(systemName: "square.and.arrow.up", label: "Export \(spec.name) as Markdown") {
                                exporting = spec
                            }
                            .disabled(workspace.documents[spec.id]?.latest == nil)
                        }
                        .padding(.vertical, DesignTokens.Spacing.s2)
                    }
                }
            }
        }
        .sheet(item: $exporting) { spec in
            ExportPreview(spec: spec, workspace: workspace) { folder in
                exporting = nil
                Task { await goals.export(documentID: spec.id, folder: folder, pickedByUser: true) }
            } onCancel: { exporting = nil }
        }
    }
}

/// The approval step for `goals.export_document`: preview first, then the user picks a folder.
private struct ExportPreview: View {
    let spec: GoalBlueprint.DocumentSpec
    let workspace: GoalWorkspace
    let onExport: (String) -> Void
    let onCancel: () -> Void

    var body: some View {
        let markdown = DocumentExport.markdown(documentID: spec.id, documents: workspace.documents,
                                               goal: workspace.goal, blueprint: workspace.blueprint) ?? ""
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
            Text("Export \(spec.name)").font(ButlerStyle.heading)
            ScrollView { Text(markdown).font(ButlerStyle.mono).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                .frame(height: 320)
            Label("Writes a new file in a folder you choose. Butler never overwrites an existing file.", systemImage: "hand.raised")
                .font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
            HStack {
                Spacer()
                Button("Cancel", action: onCancel).butlerButton(.ghost).keyboardShortcut(.cancelAction)
                Button("Choose folder and export…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.prompt = "Export here"
                    panel.message = "Choose where to save \(spec.name). Butler writes one new file there."
                    if panel.runModal() == .OK, let url = panel.url { onExport(url.path) }
                }
                .butlerButton(.primary).keyboardShortcut(.defaultAction)
            }
        }
        .padding(DesignTokens.Spacing.s5)
        .frame(width: 560)
    }
}

/// Every answer with its provenance, editable; changes mark dependent work stale (G2.1.2).
struct AssumptionsRegister: View {
    @ObservedObject var goals: GoalsViewModel
    let workspace: GoalWorkspace
    @State private var editing: String?

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
            Text("ANSWERS AND ASSUMPTIONS").font(ButlerStyle.caption.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .foregroundStyle(ButlerStyle.textSecondary).tracking(1)
            ForEach(GoalDiscovery.items(for: workspace.blueprint, answers: workspace.goal.answers)) { item in
                if editing == item.id {
                    Label(GoalPresentation.answerImpact(questionID: item.id, workspace: workspace),
                          systemImage: "arrow.triangle.branch")
                        .font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    QuestionRow(goals: goals, item: item)
                    HStack {
                        Spacer()
                        Button("Cancel change") { editing = nil }.butlerButton(.ghost)
                    }
                } else {
                    HStack {
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                            Text(item.question.prompt).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                            Text(item.value?.text ?? "—").font(ButlerStyle.body)
                        }
                        Spacer()
                        if let value = item.value {
                            Text(GoalPresentation.provenance(value.provenance)).font(ButlerStyle.caption)
                                .foregroundStyle(value.provenance == .assumed ? ButlerStyle.warning : ButlerStyle.textSecondary)
                        }
                        Button("Change") { editing = item.id }.butlerButton(.ghost)
                            .accessibilityLabel("Change: \(item.question.prompt)")
                            .accessibilityHint(GoalPresentation.answerImpact(questionID: item.id, workspace: workspace))
                    }
                }
            }
        }
        .onChange(of: workspace.goal.answers) { _, _ in editing = nil }
    }
}
