import AppKit
import ButlerCore
import Foundation
import SwiftUI

/// Settings section: pause, local learning, model access, and the Chrome connection.
struct SettingsSection: View {
    @ObservedObject var viewModel: ButlerConsoleViewModel
    @State private var advancedConnectionExpanded = false
    @State private var confirmingHistoryDeletion = false

    var body: some View {
        settingsView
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
}
