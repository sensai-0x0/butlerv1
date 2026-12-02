import AppKit
import ButlerCore
import SwiftUI
import UniformTypeIdentifiers

/// Discovery questions with Answer / Answer later / Assume for me (guided-goals G6.3).
struct GoalDiscoveryView: View {
    @ObservedObject var goals: GoalsViewModel
    let workspace: GoalWorkspace

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s4) {
            ButlerSectionHeader(title: "A few questions first.", subtitle: GoalPresentation.discoverySubtitle)
            Text(GoalPresentation.assumptionExplanation)
                .font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
            if !goals.episodes.isEmpty {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                    Menu {
                        ForEach(goals.episodes) { episode in
                            Button(episode.title) { Task { await goals.reuseAnswers(fromGoal: episode.goalID) } }
                        }
                    } label: {
                        Label("Reuse answers from a finished goal", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .fixedSize()
                    .accessibilityHint(GoalPresentation.reuseExplanation)
                    Text(GoalPresentation.reuseExplanation)
                        .font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                }
            }
            ForEach(GoalDiscovery.items(for: workspace.blueprint, answers: workspace.goal.answers)) { item in
                QuestionRow(goals: goals, item: item)
            }
            HStack {
                let missing = GoalDiscovery.missingRequired(workspace.blueprint, answers: workspace.goal.answers).count
                Text(missing == 0 ? "All required questions answered." : "\(missing) required still to answer.")
                    .font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                Spacer()
                ButlerAsyncButton(title: "Propose a plan", systemName: "arrow.right", variant: .primary) {
                    await goals.send(.proposePlan)
                }
                .disabled(missing > 0)
            }
        }
    }
}

/// Reused by the assumptions register to change an answer later.
struct QuestionRow: View {
    @ObservedObject var goals: GoalsViewModel
    let item: GoalDiscovery.Item
    @State private var text = ""

    var body: some View {
        ButlerCard {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s2) {
                HStack {
                    Text(item.question.prompt + (item.question.required ? " *" : "")).font(ButlerStyle.title)
                        .accessibilityLabel(item.question.prompt + (item.question.required ? ", required" : ""))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    statusPill
                }
                if let help = item.question.help {
                    Text(help).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                }
                input
                if item.question.kind == .longText {
                    Text(GoalPresentation.fileExplanation)
                        .font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                }
                HStack {
                    if item.question.kind == .longText {
                        Button("Use a file…") { pickFile() }.butlerButton(.ghost)
                            .accessibilityHint(GoalPresentation.fileExplanation)
                    }
                    Spacer()
                    Button("Answer later") { send(nil, .deferred) }.butlerButton(.ghost)
                    Button(GoalPresentation.saveAsAssumption) { send(text, .assumed) }.butlerButton(.secondary)
                        .accessibilityHint(GoalPresentation.assumptionExplanation)
                        .disabled(trimmed.isEmpty)
                    Button("Save answer") { send(text, .userProvided) }.butlerButton(.primary)
                        .disabled(trimmed.isEmpty)
                }
            }
        }
        .onAppear { text = item.value?.text ?? "" }
        .onChange(of: item.value?.text) { previous, incoming in
            text = GoalPresentation.syncedDraft(draft: text, previous: previous, incoming: incoming)
            trackUnsaved()
        }
        .onChange(of: text) { _, _ in trackUnsaved() }
        .onDisappear { goals.markSaved(editKey) }
    }

    private var editKey: String { "answer.\(item.question.id)" }

    /// Typing that differs from the saved answer counts as unsaved, so leaving the goal asks first.
    private func trackUnsaved() {
        if text == (item.value?.text ?? "") { goals.markSaved(editKey) } else { goals.markEdited(editKey) }
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    @ViewBuilder private var input: some View {
        switch item.question.kind {
        case .choice:
            Picker(item.question.prompt, selection: $text) {
                Text("Choose…").tag("")
                ForEach(item.question.choices ?? [], id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
        case .longText:
            TextEditor(text: $text).font(ButlerStyle.body).frame(minHeight: 72)
                .scrollContentBackground(.hidden)
                .accessibilityLabel(item.question.prompt)
        case .text, .number, .currency, .date:
            TextField(placeholder, text: $text).textFieldStyle(.roundedBorder)
                .accessibilityLabel(item.question.prompt)
        }
    }

    private var placeholder: String {
        switch item.question.kind {
        case .number: "A number"
        case .currency: "An amount, e.g. 15000"
        case .date: "YYYY-MM-DD"
        default: "Your answer"
        }
    }

    @ViewBuilder private var statusPill: some View {
        switch item.status {
        case .unanswered: ButlerStatusPill(title: "Unanswered", systemName: "circle", tone: .neutral)
        case .deferred: ButlerStatusPill(title: "Later", systemName: "clock", tone: .neutral)
        case let .answered(provenance):
            ButlerStatusPill(title: GoalPresentation.provenance(provenance),
                             systemName: provenance == .assumed ? "questionmark.circle" : "checkmark.circle",
                             tone: provenance == .assumed ? .warning : .success)
        }
    }

    private func pickFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.plainText]
        panel.prompt = "Use this file"
        panel.message = GoalPresentation.fileExplanation
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await goals.attachFile(questionID: item.question.id, url: url) }
    }

    private func send(_ value: String?, _ provenance: Provenance) {
        Task { await goals.send(.answer(questionID: item.question.id, text: value, provenance: provenance)) }
    }
}
