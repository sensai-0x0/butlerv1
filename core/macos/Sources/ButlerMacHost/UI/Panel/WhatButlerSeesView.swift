import ButlerCore
import SwiftUI

/// Live view of what Butler can observe right now, each row with its own control (task-uiux 5.3).
struct WhatButlerSeesView: View {
    @ObservedObject var assist: SelectionAssistController
    @ObservedObject var policy: AppPolicy
    @ObservedObject var tracker: FrontmostAppTracker
    @ObservedObject var settings: PanelSettingsModel

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
                row(ButlerCopy.seeScope, scope)
                row(ButlerCopy.seeDestination, "\(assist.privacy.title). \(assist.privacy.detail)")
                row(ButlerCopy.seeRetention, ButlerCopy.privacySessionOnlyDetail)
                HStack(spacing: DesignTokens.Spacing.s2) {
                    Button(settings.paused ? ButlerCopy.menuResume : ButlerCopy.menuPause) { settings.onTogglePause() }
                        .butlerButton(.secondary)
                    Button(ButlerCopy.seeForget) { assist.forgetSession() }
                        .butlerButton(.ghost)
                        .disabled(assist.history.isEmpty && assist.currentContext == nil)
                }
            }
            .padding(.top, DesignTokens.Spacing.s3)
        } label: {
            Label("What Butler can see", systemImage: "eye")
                .font(ButlerStyle.label)
        }
    }

    private var scope: String {
        guard !settings.paused, assist.permission.isTrusted,
              policy.isEnabled(bundleID: tracker.bundleID) else { return ButlerCopy.seeScopeNone }
        switch assist.state {
        case .dormant: return ButlerCopy.seeScopeNone
        case .aware, .offering, .working: return ButlerCopy.seeScopeSelection
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
            Text(label).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
            Text(value).font(ButlerStyle.body).foregroundStyle(ButlerStyle.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Shortcut, placement and per-app controls (task-uiux 2.2, 3.4, 5.5).
struct PanelSettingsView: View {
    @ObservedObject var settings: PanelSettingsModel
    @ObservedObject var policy: AppPolicy
    let placement: PanelPlacement
    let onPlacement: (PanelPlacement) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
            Picker(ButlerCopy.settingsHotkey, selection: Binding(
                get: { settings.hotkey },
                set: { settings.chooseHotkey($0) }
            )) {
                ForEach(HotkeyCombo.choices) { Text($0.label).tag($0) }
            }
            if let note = settings.hotkeyNote {
                Text(note).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.warning)
            }
            quickBarSettings
            Picker(ButlerCopy.panelPlacement, selection: Binding(get: { placement }, set: { onPlacement($0) })) {
                ForEach(PanelPlacement.allCases) { Text($0.title).tag($0) }
            }
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                Text(ButlerCopy.settingsApps).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                ForEach(appRows, id: \.id) { app in
                    Toggle(app.name, isOn: Binding(
                        get: { policy.isEnabled(bundleID: app.id) },
                        set: { policy.setEnabled($0, bundleID: app.id) }
                    ))
                    .toggleStyle(.checkbox)
                }
            }
        }
        .font(ButlerStyle.body)
    }

    /// Butler bar shortcut and the opt-in double-Control gesture (ADR-0025).
    private var quickBarSettings: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
            LabeledContent(ButlerCopy.quickbarShortcut, value: settings.quickBarShortcut)
            Toggle(ButlerCopy.quickbarDoubleControlLabel, isOn: Binding(
                get: { settings.doubleControlOn },
                set: { settings.setDoubleControl($0) }
            ))
            .toggleStyle(.switch)
            Text(ButlerCopy.quickbarDoubleControlDetail)
                .font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if settings.doubleControlNeedsAccess {
                Text(ButlerCopy.quickbarDoubleControlNeedsAccess)
                    .font(ButlerStyle.caption).foregroundStyle(ButlerStyle.warning)
                    .fixedSize(horizontal: false, vertical: true)
                Button(ButlerCopy.quickbarDoubleControlOpenSettings) { settings.onOpenAccessibilitySettings() }
                    .butlerButton(.ghost)
            }
        }
    }

    /// Starter apps plus anything else the user enabled from "What Butler can see now".
    private var appRows: [AppPolicy.StarterApp] {
        let starters = AppPolicy.starterApps
        let extra = policy.enabledBundleIDs
            .filter { id in !starters.contains { $0.id == id } }
            .sorted()
            .map { AppPolicy.StarterApp(id: $0, name: $0) }
        return starters + extra
    }
}
