import ButlerCore
import SwiftUI

/// The Butler panel's three regions: Context, Conversation/Actions, Results (task-uiux 3.4).
/// In palette placement only the instruction field and its outcome are shown.
struct ButlerPanelView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case butler = "Butler", settings = "Settings"
        var id: String { rawValue }
    }

    @ObservedObject var model: ButlerPanelModel
    @ObservedObject var assist: SelectionAssistController
    @ObservedObject var settings: PanelSettingsModel
    @ObservedObject var tracker: FrontmostAppTracker
    let compact: Bool
    let initialTab: Tab
    let onPlacement: (PanelPlacement) -> Void
    let onClose: () -> Void

    @State private var tab: Tab = .butler
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
            header
            if tab == .settings {
                PanelSettingsView(settings: settings, policy: assist.policy,
                                  placement: PanelPlacement.stored(), onPlacement: onPlacement)
            } else {
                if !compact {
                    WhatButlerSeesView(assist: assist, policy: assist.policy, tracker: tracker, settings: settings)
                    Divider()
                }
                actions
                results
                if !compact { history }
            }
        }
        .padding(DesignTokens.Spacing.s4)
        .padding(.top, DesignTokens.Spacing.s2)
        .frame(minWidth: DesignTokens.Size.panelWidth, maxWidth: DesignTokens.Size.panelMaxWidth, alignment: .topLeading)
        .background(ButlerStyle.surface)
        .onAppear {
            tab = initialTab
            fieldFocused = true
        }
    }

    private var header: some View {
        HStack(spacing: DesignTokens.Spacing.s2) {
            EnsoGlyph(size: 14)
            Picker("", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Spacer()
            Text(assist.privacy.title).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
            Button(ButlerCopy.menuWorkflowMirror) { settings.onOpenConsole() }.buttonStyle(.link).font(ButlerStyle.caption)
        }
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s2) {
            TextField(ButlerCopy.palettePlaceholder, text: $model.instruction)
                .textFieldStyle(.roundedBorder)
                .font(ButlerStyle.body)
                .focused($fieldFocused)
                .onSubmit { model.submit() }
                .accessibilityLabel(ButlerCopy.palettePlaceholder)
            if case let .planned(plan) = model.phase {
                PlanView(plan: plan, onConfirm: model.confirm, onCancel: model.reset)
            }
        }
    }

    @ViewBuilder private var results: some View {
        switch model.phase {
        case .idle, .planned:
            EmptyView()
        case let .running(step):
            HStack(spacing: DesignTokens.Spacing.s2) {
                ProgressView().controlSize(.small)
                Text(step).font(ButlerStyle.body).foregroundStyle(ButlerStyle.textSecondary)
            }
        case let .done(output, summary):
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s2) {
                Label(summary, systemImage: "checkmark.circle").font(ButlerStyle.caption).foregroundStyle(ButlerStyle.success)
                if !output.isEmpty {
                    ScrollView { Text(output).font(ButlerStyle.body).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(maxHeight: 220)
                }
                if !assist.history.isEmpty, compact {
                    Button(ButlerCopy.actionUndo) { assist.undo() }
                }
            }
        case let .needsInput(question):
            Text(question).font(ButlerStyle.body).foregroundStyle(ButlerStyle.warning)
                .fixedSize(horizontal: false, vertical: true)
        case let .failed(reason):
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                Text(reason).font(ButlerStyle.body).foregroundStyle(ButlerStyle.danger)
                    .fixedSize(horizontal: false, vertical: true)
                Button(ButlerCopy.actionRetry) { model.submit() }
            }
        }
    }

    @ViewBuilder private var history: some View {
        if !assist.history.isEmpty {
            Divider()
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                Text(ButlerCopy.panelSession).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                ForEach(Array(assist.history.enumerated()), id: \.offset) { _, change in
                    Text(ButlerCopy.panelReplaced(text: String(change.originalText.prefix(40))))
                        .font(ButlerStyle.caption).lineLimit(1)
                }
                Button(ButlerCopy.actionUndo) { assist.undo() }
            }
        }
    }
}

/// Interpreted plan, affected scope and confirmation (docs/butler-uiux.md "Command-first").
private struct PlanView: View {
    let plan: PalettePlan
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s2) {
            Text(ButlerCopy.palettePlanTitle).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
            ForEach(Array(plan.steps.enumerated()), id: \.offset) { index, step in
                Text("\(index + 1). \(step.summary)").font(ButlerStyle.body)
            }
            Text(ButlerCopy.paletteScope(scope: plan.scope)).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
            HStack {
                Text(ButlerCopy.paletteConfirm).font(ButlerStyle.body)
                Spacer()
                Button(ButlerCopy.actionCancel, action: onCancel).keyboardShortcut(.cancelAction)
                Button(ButlerCopy.actionContinue, action: onConfirm).keyboardShortcut(.defaultAction)
            }
        }
        .padding(DesignTokens.Spacing.s3)
        .background(RoundedRectangle(cornerRadius: DesignTokens.Radius.md).fill(ButlerStyle.raised))
        .accessibilityElement(children: .contain)
    }
}
