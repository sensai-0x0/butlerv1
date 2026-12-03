import ButlerCore
import SwiftUI

/// Settings card for the cloud model (P3.1, P3.2): an off-by-default consent toggle that says
/// exactly what leaves the Mac, and a Keychain-only key field.
struct CloudModelSettingsCard: View {
    @ObservedObject var viewModel: ButlerConsoleViewModel

    private var keyInputIsEmpty: Bool {
        viewModel.anthropicKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ButlerCard {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s4) {
                SettingsHeading(title: ButlerCopy.cloudHeading, systemName: "cloud")
                Toggle(isOn: Binding(
                    get: { viewModel.cloudInferenceEnabled },
                    set: { next in Task { await viewModel.setCloudInferenceEnabled(next) } }
                )) {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                        Text(ButlerCopy.cloudToggle).font(ButlerStyle.title)
                        Text(ButlerCopy.cloudExplainer)
                            .font(ButlerStyle.caption)
                            .foregroundStyle(ButlerStyle.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.switch)
                .disabled(!viewModel.butlerEnabled)
                .accessibilityHint(ButlerCopy.cloudExplainer)

                Divider().overlay(ButlerStyle.line)

                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.s1) {
                        Text(viewModel.hasAnthropicCredential ? ButlerCopy.cloudKeySaved : ButlerCopy.cloudKeyMissing)
                            .font(ButlerStyle.title)
                        Text(viewModel.usesDevelopmentDotenv
                             ? "Development keys are loaded from .env or .env.development and never copied into Keychain."
                             : ButlerCopy.cloudKeyStorage)
                            .font(ButlerStyle.caption)
                            .foregroundStyle(ButlerStyle.textSecondary)
                    }
                    Spacer()
                    ButlerStatusPill(
                        title: viewModel.cloudInferenceEnabled ? ButlerCopy.cloudStatusOn : ButlerCopy.cloudStatusOff,
                        systemName: viewModel.cloudInferenceEnabled ? "cloud" : "lock",
                        tone: viewModel.cloudInferenceEnabled ? .success : .neutral
                    )
                }
                if viewModel.hasAnthropicCredential && viewModel.hasGeminiCredential {
                    Picker(ButlerCopy.cloudFastLabel, selection: Binding(
                        get: { viewModel.cloudFastProvider },
                        set: { next in Task { await viewModel.setCloudFastProvider(next) } }
                    )) {
                        Text(ButlerCopy.cloudFastAnthropic).tag("anthropic")
                        Text(ButlerCopy.cloudFastGemini).tag("gemini")
                    }
                    .pickerStyle(.segmented)
                    .font(ButlerStyle.caption)
                    .help(ButlerCopy.cloudFastHelp)
                }
                Text(ButlerCopy.cloudFastHelp)
                    .font(ButlerStyle.caption)
                    .foregroundStyle(ButlerStyle.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(ButlerCopy.cloudPrivacy)
                    .font(ButlerStyle.caption)
                    .foregroundStyle(ButlerStyle.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if viewModel.usesDevelopmentDotenv {
                    Label("Credential source: dotenv", systemImage: "doc.text")
                        .font(ButlerStyle.caption)
                        .foregroundStyle(ButlerStyle.textSecondary)
                } else {
                    HStack {
                        SecureField(ButlerCopy.cloudKeyPlaceholder, text: $viewModel.anthropicKeyInput)
                            .textFieldStyle(.roundedBorder)
                            .font(ButlerStyle.body)
                            .accessibilityLabel(ButlerCopy.cloudKeyAccessibility)
                            .onSubmit { Task { await viewModel.saveAnthropicCredential() } }
                        ButlerAsyncButton(title: ButlerCopy.cloudKeySave, systemName: "key", variant: .secondary) {
                            await viewModel.saveAnthropicCredential()
                        }
                        .disabled(keyInputIsEmpty)
                        if viewModel.hasAnthropicCredential {
                            ButlerAsyncButton(title: ButlerCopy.cloudKeyRemove, systemName: "trash", variant: .destructive) {
                                await viewModel.removeAnthropicCredential()
                            }
                        }
                    }
                }
            }
        }
    }
}
