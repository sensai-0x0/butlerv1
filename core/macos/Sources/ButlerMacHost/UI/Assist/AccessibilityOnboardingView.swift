import ButlerCore
import SwiftUI

/// Explains Accessibility access before System Settings opens (task-uiux 5.1), and lets the
/// user choose the starter apps Butler may help in. Advances on its own once access is granted.
struct AccessibilityOnboardingView: View {
    @ObservedObject var permission: AccessibilityPermission
    @ObservedObject var policy: AppPolicy
    let onDone: () -> Void

    @State private var picked: Set<String> = Set(AppPolicy.starterApps.map(\.id))
    @State private var opened = false

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s3) {
            HStack(spacing: DesignTokens.Spacing.s2) {
                EnsoGlyph(size: 16)
                Text(ButlerCopy.permissionAccessibilityTitle)
                    .font(ButlerStyle.title)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(ButlerCopy.permissionAccessibilityBody)
                .font(ButlerStyle.body)
                .foregroundStyle(ButlerStyle.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                Text(ButlerCopy.settingsApps).font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
                ForEach(AppPolicy.starterApps) { app in
                    Toggle(app.name, isOn: binding(for: app.id))
                        .toggleStyle(.checkbox)
                        .font(ButlerStyle.body)
                }
            }

            statusLine

            HStack(spacing: DesignTokens.Spacing.s2) {
                if permission.isTrusted {
                    Button(ButlerCopy.actionContinue) { finish() }.keyboardShortcut(.defaultAction)
                } else {
                    Button(ButlerCopy.permissionAccessibilityOpen) {
                        policy.completeOnboarding(enabling: Array(picked))
                        opened = true
                        permission.openSystemSettings()
                    }
                    .keyboardShortcut(.defaultAction)
                    Button(ButlerCopy.permissionAccessibilityLater) {
                        policy.completeOnboarding(enabling: Array(picked))
                        onDone()
                    }
                }
            }
        }
        .padding(DesignTokens.Spacing.s4)
        .frame(width: DesignTokens.Size.panelWidth)
        .background(ButlerSurface(cornerRadius: DesignTokens.Radius.lg))
        .padding(8)
        .onAppear { permission.startWatching() }
        .onDisappear { permission.stopWatching() }
        .onChange(of: permission.isTrusted) { _, trusted in
            if trusted, opened { finish() }
        }
    }

    @ViewBuilder private var statusLine: some View {
        if permission.isTrusted {
            Label(ButlerCopy.permissionAccessibilityGranted, systemImage: "checkmark.circle")
                .font(ButlerStyle.caption).foregroundStyle(ButlerStyle.success)
        } else if opened {
            Label(ButlerCopy.permissionAccessibilityWaiting, systemImage: "hourglass")
                .font(ButlerStyle.caption).foregroundStyle(ButlerStyle.textSecondary)
        }
    }

    private func binding(for id: String) -> Binding<Bool> {
        Binding(
            get: { picked.contains(id) },
            set: { on in
                if on { picked.insert(id) } else { picked.remove(id) }
            }
        )
    }

    private func finish() {
        policy.completeOnboarding(enabling: Array(picked))
        onDone()
    }
}
