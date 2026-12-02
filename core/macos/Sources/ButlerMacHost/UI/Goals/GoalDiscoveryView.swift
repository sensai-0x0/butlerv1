import ButlerCore
import SwiftUI

/// Discovery questions with Answer / Answer later / Assume for me (guided-goals G6.3).
struct GoalDiscoveryView: View {
    @ObservedObject var goals: GoalsViewModel
    let workspace: GoalWorkspace

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s4) {
            ButlerSectionHeader(title: "A few questions first.",
                                subtitle: "Answer what you know. Defer the rest, or ask Butler to assume and confirm it later.")
            if !goals.episodes.isEmpty {
                Menu {
                    ForEach(goals.episodes) { episode in
                        Button(episode.title) { Task { await goals.reuseAnswers(fromGoal: episode.goalID) } }
                    }
                } label: {
                    Label("Reuse answers from a finished goal", systemImage: "arrow.triangle.2.circlepath")
                }
                .fixedSize()
                .help("Copies your confirmed answers as assumptions. You confirm each one before work relies on it.")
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
                    Spacer()
                    statusPill
                }
                if let help = item.question.help {
                    Text(help).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                }
                input
                HStack {
                    Spacer()
                    Button("Answer later") { send(nil, .deferred) }.butlerButton(.ghost)
                    Button("Assume for me") { send(text, .assumed) }.butlerButton(.secondary)
                        .help("Butler records this as an assumption you must confirm before dependent work is approved")
                        .disabled(trimmed.isEmpty)
                    Button("Save answer") { send(text, .userProvided) }.butlerButton(.primary)
                        .disabled(trimmed.isEmpty)
                }
            }
        }
        .onAppear { text = item.value?.text ?? "" }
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

    private func send(_ value: String?, _ provenance: Provenance) {
        Task { await goals.send(.answer(questionID: item.question.id, text: value, provenance: provenance)) }
    }
}
