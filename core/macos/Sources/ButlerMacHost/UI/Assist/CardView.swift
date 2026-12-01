import ButlerCore
import SwiftUI

/// Callbacks the card needs; implemented by `SelectionAssistController`.
@MainActor
protocol CardActions: AnyObject {
    func perform(_ action: AssistAction)
    func apply(_ result: AssistResult)
    func copy(_ text: String)
    func discard()
    func undo()
    func retry()
    func resolve(_ restriction: Restriction)
    func dismissSuggestion()
}

/// Non-modal card for one context (task-uiux 3.3): context label, excerpt, actions or
/// result, then a caption with privacy status and the reason Butler appeared.
struct CardView: View {
    let context: ContextObject
    let result: ResultState
    let privacy: PrivacyStatus
    weak var actions: CardActions?

    @State private var shown = false

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s2) {
            header
            ResultSection(result: result, actions: actions)
            caption
        }
        .padding(DesignTokens.Spacing.s3)
        .frame(minWidth: DesignTokens.Size.cardMinWidth, maxWidth: DesignTokens.Size.cardMaxWidth, alignment: .leading)
        .background(ButlerSurface(cornerRadius: DesignTokens.Radius.md))
        .padding(6)
        .scaleEffect(shown ? 1 : DesignTokens.Motion.cardScaleFrom)
        .opacity(shown ? 1 : 0)
        .onAppear { withAnimation(ButlerStyle.animation(DesignTokens.Motion.base)) { shown = true } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Butler")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: DesignTokens.Spacing.s1 + 2) {
                EnsoGlyph(size: 11)
                Text(ButlerCopy.contextLabelSelection)
                    .font(ButlerStyle.caption)
                    .foregroundStyle(ButlerStyle.textSecondary)
            }
            if let excerpt = context.textBlock?.text {
                Text("“\(excerpt.trimmingCharacters(in: .whitespacesAndNewlines))”")
                    .font(ButlerStyle.body)
                    .foregroundStyle(ButlerStyle.textPrimary)
                    .lineLimit(2)
                    .truncationMode(.tail)
            }
        }
    }

    private var caption: some View {
        HStack(spacing: DesignTokens.Spacing.s1) {
            Circle().fill(privacy == .localOnly ? ButlerStyle.accent : ButlerStyle.warning)
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)
            Text(captionText)
                .font(ButlerStyle.caption)
                .foregroundStyle(ButlerStyle.textSecondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    private var captionText: String {
        let reason = context.rationale.map { ", \($0)" } ?? ""
        return "\(privacy.title)\(reason)"
    }
}

/// Renders the six result states (task-uiux 6.4).
private struct ResultSection: View {
    let result: ResultState
    weak var actions: CardActions?

    var body: some View {
        switch result {
        case .idle:
            actionRow
        case let .thinking(action):
            HStack(spacing: DesignTokens.Spacing.s2) {
                ProgressView().controlSize(.small)
                Text(ButlerCopy.resultThinking).font(ButlerStyle.body).foregroundStyle(ButlerStyle.textSecondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(action.title). \(ButlerCopy.resultThinking)")
        case let .ready(output):
            ReadyView(result: output, actions: actions)
        case .applied:
            message(ButlerCopy.applyDone, tint: ButlerStyle.success) {
                Button(ButlerCopy.actionUndo) { actions?.undo() }.keyboardShortcut("z", modifiers: .command)
                Button(ButlerCopy.actionDismiss) { actions?.discard() }
            }
        case let .needsInput(question):
            message(question, tint: ButlerStyle.warning) {
                Button(ButlerCopy.actionCancel) { actions?.discard() }
            }
        case let .failed(reason):
            message(reason, tint: ButlerStyle.danger) {
                Button(ButlerCopy.actionRetry) { actions?.retry() }.keyboardShortcut(.defaultAction)
                Button(ButlerCopy.actionDismiss) { actions?.discard() }
            }
        case let .restricted(restriction):
            message(restriction.message, tint: ButlerStyle.warning) {
                if restriction == .accessibilityPermission {
                    Button(ButlerCopy.permissionAccessibilityOpen) { actions?.resolve(restriction) }
                        .keyboardShortcut(.defaultAction)
                }
                Button(ButlerCopy.actionDismiss) { actions?.discard() }
            }
        }
    }

    private var actionRow: some View {
        HStack(spacing: DesignTokens.Spacing.s2) {
            ForEach(AssistAction.allCases, id: \.self) { action in
                Button(action.title) { actions?.perform(action) }
                    .accessibilityLabel(action.accessibilityLabel)
            }
            Spacer(minLength: 0)
            Button(ButlerCopy.actionDismiss) { actions?.dismissSuggestion() }
                .buttonStyle(.borderless)
                .foregroundStyle(ButlerStyle.textSecondary)
        }
        .controlSize(.regular)
    }

    private func message<Buttons: View>(_ text: String, tint: Color, @ViewBuilder buttons: () -> Buttons) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s2) {
            HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.s2) {
                Rectangle().fill(tint).frame(width: 3).accessibilityHidden(true)
                Text(text).font(ButlerStyle.body).foregroundStyle(ButlerStyle.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: DesignTokens.Spacing.s2) { buttons() }
        }
    }
}

private struct ReadyView: View {
    let result: AssistResult
    weak var actions: CardActions?

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s2) {
            if result.action.modifiesSelection {
                Text(ButlerCopy.resultReady).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                ScrollView { DiffView(segments: result.diff) }.frame(maxHeight: 180)
            } else {
                ScrollView {
                    Text(result.output).font(ButlerStyle.body).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 180)
            }
            HStack(spacing: DesignTokens.Spacing.s2) {
                if result.action.modifiesSelection {
                    Button(ButlerCopy.actionApply) { actions?.apply(result) }.keyboardShortcut(.defaultAction)
                }
                Button(ButlerCopy.actionCopyResult) { actions?.copy(result.output) }
                Button(ButlerCopy.actionDiscard) { actions?.discard() }
            }
        }
    }
}
