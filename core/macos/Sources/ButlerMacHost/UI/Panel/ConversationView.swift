import ButlerCore
import ButlerIntelligenceHost
import SwiftUI

/// The Ask tab (P4.5): streaming answers, Stop, Try again, Save/Forget, and a larger-model option.
/// Answers stream into place without moving focus; VoiceOver is told when an answer is ready.
struct ConversationView: View {
    @ObservedObject var model: ConversationViewModel
    @ObservedObject var runtime: IntelligenceRuntimeController
    @ObservedObject var goals: SuggestedGoalCenter
    @ObservedObject var lessons: LessonCenter
    @FocusState private var inputFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
            if let notice = availabilityNotice {
                Text(notice)
                    .font(ButlerStyle.caption)
                    .foregroundStyle(ButlerStyle.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            transcript
            if let goal = model.suggestedGoal {
                HStack(spacing: DesignTokens.Spacing.s2) {
                    Text(ButlerCopy.goalSuggest).font(ButlerStyle.caption)
                    Spacer()
                    ButlerAsyncButton(title: ButlerCopy.goalPlan, systemName: "list.number", variant: .secondary) {
                        model.dismissGoalSuggestion()
                        _ = await goals.plan(goal)
                    }
                    Button(ButlerCopy.goalDismiss, action: model.dismissGoalSuggestion).butlerButton(.ghost)
                }
            }
            composer
            footer
            SuggestedGoalsSection(center: goals)
            LessonsSection(center: lessons)
        }
    }

    private var availabilityNotice: String? {
        switch runtime.status {
        case .ready: nil
        case .starting: ButlerCopy.conversationStarting
        case .failed: ButlerCopy.conversationFailed
        case .off(.consentOff): ButlerCopy.conversationOff
        case .off(.noKey): ButlerCopy.conversationNoKey
        case .off(.unavailableInThisBuild): ButlerCopy.conversationUnavailable
        }
    }

    private var isReady: Bool {
        if case .ready = runtime.status { true } else { false }
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
                    ForEach(model.transcript.turns) { turn in
                        TurnRow(turn: turn, onRetry: model.retry, onReveal: { ref in Task { await model.reveal(ref) } },
                                onAsk: { question in
                                    model.input = question
                                    inputFocused = true
                                })
                            .id(turn.id)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 120, maxHeight: 360)
            .onChange(of: model.transcript.turns.last?.text) { _, _ in
                if let last = model.transcript.turns.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: DesignTokens.Spacing.s2) {
            TextField(ButlerCopy.conversationPlaceholder, text: $model.input, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .font(ButlerStyle.body)
                .lineLimit(1...4)
                .focused($inputFocused)
                .disabled(!isReady)
                .onSubmit(model.send)
            if model.transcript.isStreaming {
                Button(ButlerCopy.conversationStop, action: model.stop)
                    .butlerButton(.secondary)
                    .keyboardShortcut(".", modifiers: .command)
            } else {
                Button(ButlerCopy.conversationSend, action: model.send)
                    .butlerButton(.primary)
                    .disabled(!isReady || !model.canSend)
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s2) {
            Toggle(ButlerCopy.conversationLarger, isOn: $model.useLargerModel)
                .toggleStyle(.checkbox)
                .font(ButlerStyle.caption)
                .help(ButlerCopy.conversationLargerHelp)
            HStack {
                Text(model.saved ? ButlerCopy.conversationSaved : ButlerCopy.conversationEphemeral)
                    .font(ButlerStyle.caption)
                    .foregroundStyle(ButlerStyle.textSecondary)
                Spacer()
                if !model.transcript.turns.isEmpty {
                    if !model.saved {
                        ButlerAsyncButton(title: ButlerCopy.conversationSave, systemName: "tray.and.arrow.down", variant: .ghost) {
                            await model.save()
                        }
                    }
                    ButlerAsyncButton(title: ButlerCopy.conversationForget, systemName: "trash", variant: .ghost) {
                        await model.forget()
                    }
                }
            }
            if model.transcript.totalTokens > 0 {
                Text(model.budgetExceeded
                     ? ButlerCopy.conversationBudgetWarning(tokens: model.softBudget.formatted())
                     : ButlerCopy.conversationUsage(tokens: model.transcript.totalTokens.formatted()))
                    .font(ButlerStyle.caption.monospacedDigit())
                    .foregroundStyle(model.budgetExceeded ? ButlerStyle.warning : ButlerStyle.textSecondary)
            }
        }
    }
}

private struct TurnRow: View {
    let turn: ConversationTranscript.Turn
    let onRetry: () -> Void
    let onReveal: (String) -> Void
    let onAsk: (String) -> Void

    private var tierLabel: String? {
        switch turn.tier {
        case "fast": ButlerCopy.conversationTierFast
        case "standard": ButlerCopy.conversationTierStandard
        case "deep": ButlerCopy.conversationTierDeep
        default: nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
            Text(turn.text.isEmpty && turn.state == .streaming ? "…" : turn.text)
                .font(ButlerStyle.body)
                .foregroundStyle(turn.role == .user ? ButlerStyle.textSecondary : ButlerStyle.textPrimary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(turn.role == .user ? "You: \(turn.text)" : turn.text)
            switch turn.state {
            case .failed(let failure):
                HStack {
                    Text(ConversationViewModel.message(for: failure))
                        .font(ButlerStyle.caption)
                        .foregroundStyle(ButlerStyle.danger)
                    if failure.isRetryable {
                        Button(ButlerCopy.conversationRetry, action: onRetry).butlerButton(.ghost)
                    }
                }
            case .stopped:
                HStack {
                    Text(ButlerCopy.conversationStopped).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                    Button(ButlerCopy.conversationRetry, action: onRetry).butlerButton(.ghost)
                }
            case .complete where turn.role == .assistant:
                if !turn.sources.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ButlerCopy.conversationSources).font(ButlerStyle.caption.weight(.semibold))
                            .foregroundStyle(ButlerStyle.textSecondary)
                        ForEach(Array(turn.sources.enumerated()), id: \.element.id) { index, source in
                            let title = source.title ?? source.sourceRef
                            Button("[\(index + 1)] \(title)") { onReveal(source.sourceRef) }
                                .buttonStyle(.link)
                                .font(ButlerStyle.caption)
                                .accessibilityLabel(ButlerCopy.conversationSourceOpen(title: title))
                        }
                    }
                }
                if let card = turn.card {
                    ReasoningCardView(card: card, sources: turn.sources, onReveal: onReveal, onAsk: onAsk)
                }
                if let model = turn.model {
                    Text(ButlerCopy.conversationAnsweredBy(model: tierLabel.map { "\(model) · \($0)" } ?? model))
                        .font(ButlerStyle.caption)
                        .foregroundStyle(ButlerStyle.textSecondary)
                }
            default:
                EmptyView()
            }
        }
    }
}
