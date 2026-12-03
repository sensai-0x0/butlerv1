import ButlerCore
import SwiftUI

/// The Butler bar: one input, and at most one row beneath it. Fixed width; as tall as its content.
///
/// Keys: Return runs the row's main action, ↑↓ step through matches, Tab shows why,
/// ⌘. is "Not now", ⌘O opens the full app, Esc closes without changing anything.
public struct QuickBarView: View {
    @ObservedObject var model: QuickBarModel
    let theme: QuickBarTheme
    let openAppShortcut: String

    @FocusState private var inputFocused: Bool
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    public init(model: QuickBarModel, theme: QuickBarTheme, openAppShortcut: String) {
        self.model = model
        self.theme = theme
        self.openAppShortcut = openAppShortcut
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: theme.metrics.radius, style: .continuous)
        VStack(spacing: 0) {
            inputRow
            if model.rowVisible {
                Rectangle().fill(theme.palette.line).frame(height: 1)
                row
                    .frame(height: theme.metrics.itemHeight)
                    .transition(.opacity)
            }
        }
        .frame(width: theme.metrics.width)
        .background(QuickBarGlass())
        .clipShape(shape)
        .overlay(shape.strokeBorder(colorScheme == .dark ? theme.palette.rimDark : theme.palette.rimLight, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.28), radius: 22, y: 12)
        .scaleEffect(shown || reduceMotion ? 1 : 0.97, anchor: .top)
        .opacity(shown ? 1 : 0)
        .animation(theme.motion(theme.move, reduce: reduceMotion), value: model.rowVisible)
        .padding(theme.metrics.shadowMargin)
        .frame(width: theme.windowSize.width, height: theme.windowSize.height, alignment: .top)
        .onAppear(perform: enter)
        .onChange(of: model.presentation) { _, _ in enter() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(ButlerCopy.quickbarLabel)
    }

    // MARK: Input

    private var inputRow: some View {
        HStack(spacing: theme.metrics.gap) {
            QuickBarPresenceMark(presence: model.presence, presentation: model.presentation, theme: theme)
            TextField(ButlerCopy.quickbarPlaceholder, text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: theme.metrics.inputFontSize))
                .foregroundStyle(theme.palette.textPrimary)
                .focused($inputFocused)
                .onSubmit { model.submit() }
                .onKeyPress(.upArrow) { step(-1) }
                .onKeyPress(.downArrow) { step(1) }
                .onKeyPress(.tab) {
                    model.toggleReason()
                    return .handled
                }
                .accessibilityLabel(ButlerCopy.quickbarPlaceholder)
            Button(action: model.openApp) {
                Image(systemName: "macwindow")
            }
            .buttonStyle(QuickBarIconButtonStyle(theme: theme, filled: false))
            .keyboardShortcut("o", modifiers: .command)
            .help(ButlerCopy.quickbarOpenAppHelp(shortcut: openAppShortcut))
            .accessibilityLabel(ButlerCopy.quickbarOpenApp)
            Button(action: model.submit) {
                Image(systemName: "arrow.up")
            }
            .buttonStyle(QuickBarIconButtonStyle(theme: theme, filled: model.isTyping))
            .disabled(!model.isTyping && model.item == nil)
            .accessibilityLabel(model.isTyping ? (model.selectedResult?.actionLabel ?? ButlerCopy.quickbarRun)
                                               : (model.item?.primary.label ?? ButlerCopy.quickbarRun))
        }
        .padding(.horizontal, theme.metrics.inset)
        .frame(height: theme.metrics.inputHeight)
    }

    // MARK: Row

    @ViewBuilder private var row: some View {
        if model.isTyping, let result = model.selectedResult {
            resultRow(result)
        } else if let item = model.item {
            itemRow(item)
        }
    }

    private func resultRow(_ result: QuickBarResult) -> some View {
        HStack(spacing: theme.metrics.gap) {
            labels(title: result.title, detail: result.detail)
                .id(result.id)
                .transition(reduceMotion ? .opacity : .push(from: .bottom))
            Spacer(minLength: theme.metrics.gap)
            if model.results.count > 1 {
                Text(ButlerCopy.quickbarPosition(index: "\(model.selection + 1)", count: "\(model.results.count)"))
                    .font(.system(size: theme.metrics.captionSize).monospacedDigit())
                    .foregroundStyle(theme.palette.textSecondary)
            }
            Button(result.actionLabel) { model.submit() }
                .buttonStyle(QuickBarButtonStyle(kind: .primary, theme: theme))
        }
        .padding(.horizontal, theme.metrics.inset)
        .animation(theme.motion(theme.move, reduce: reduceMotion), value: model.selection)
        .accessibilityElement(children: .combine)
    }

    private func itemRow(_ item: QuickBarItem) -> some View {
        HStack(spacing: theme.metrics.gap) {
            labels(title: item.title, detail: model.showReason ? (item.reason ?? item.detail) : item.detail)
            Spacer(minLength: theme.metrics.gap)
            if item.reason != nil {
                Button(ButlerCopy.quickbarWhy) { model.toggleReason() }
                    .buttonStyle(QuickBarButtonStyle(kind: .secondary, theme: theme, selected: model.showReason))
                    .accessibilityAddTraits(model.showReason ? .isSelected : [])
            }
            if let dismiss = item.dismiss {
                Button(dismiss.label) { model.run(dismiss) }
                    .buttonStyle(QuickBarButtonStyle(kind: .secondary, theme: theme))
                    .keyboardShortcut(".", modifiers: .command)
            }
            Button(item.primary.label) { model.run(item.primary) }
                .buttonStyle(QuickBarButtonStyle(kind: .primary, theme: theme))
        }
        .padding(.horizontal, theme.metrics.inset)
        .id(item.id)
        .transition(reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                                          removal: .opacity))
        .animation(theme.motion(theme.move, reduce: reduceMotion), value: item.id)
        .animation(theme.motion(theme.move, reduce: reduceMotion), value: model.showReason)
    }

    private func labels(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: theme.metrics.bodySize, weight: .medium))
                .foregroundStyle(theme.palette.textPrimary)
            Text(detail)
                .font(.system(size: theme.metrics.captionSize))
                .foregroundStyle(theme.palette.textSecondary)
                .contentTransition(.opacity)
        }
        .lineLimit(1)
        .truncationMode(.tail)
    }

    // MARK: Behaviour

    private func step(_ offset: Int) -> KeyPress.Result {
        guard model.isTyping else { return .ignored }
        model.move(by: offset)
        return .handled
    }

    private func enter() {
        shown = false
        inputFocused = true
        withAnimation(theme.motion(theme.pop, reduce: reduceMotion)) { shown = true }
    }
}
