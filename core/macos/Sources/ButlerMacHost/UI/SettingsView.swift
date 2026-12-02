import ButlerCore
import SwiftUI

/// The rarely-used setup: Chrome connection, AI key, notes folder, and forgetting.
/// Day-to-day switches live in the ⌘K actions list instead.
struct SettingsView: View {
    @ObservedObject var viewModel: ButlerConsoleViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ButlerTheme.Space.md) {
                group("Chrome connection") {
                    // Butler sets this up at launch for every Chromium browser; Repair re-runs it.
                    Text(viewModel.nativeMessagingStatus)
                        .font(PanelFont.caption).foregroundStyle(ButlerTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Repair Chrome connection") { Task { await viewModel.syncNativeMessagingHosts() } }
                        .buttonStyle(QuietButtonStyle())
                    DisclosureGroup("Another extension build") {
                        TextField("Extension ID", text: $viewModel.chromeExtensionID).textFieldStyle(.roundedBorder)
                    }
                    .font(PanelFont.caption)
                }
                group("AI drafting") {
                    Text(viewModel.hasGeminiCredential
                         ? "A Gemini key is saved in your Keychain."
                         : "Without a key, Butler drafts updates on this Mac with built-in rules.")
                        .font(PanelFont.caption).foregroundStyle(ButlerTheme.muted)
                    HStack {
                        SecureField("Gemini API key", text: $viewModel.geminiInput).textFieldStyle(.roundedBorder)
                        Button("Save key") { Task { await viewModel.saveGeminiCredential() } }
                            .buttonStyle(QuietButtonStyle())
                            .disabled(viewModel.geminiInput.isEmpty)
                    }
                }
                group("Notes") {
                    Text(viewModel.authorizedFolders.isEmpty
                         ? "Butler can read notes only from folders you choose."
                         : "Reading notes from \(viewModel.authorizedFolders.count) folder\(viewModel.authorizedFolders.count == 1 ? "" : "s").")
                        .font(PanelFont.caption).foregroundStyle(ButlerTheme.muted)
                    Button("Choose a notes folder…") { viewModel.pickNotesFolder() }.buttonStyle(QuietButtonStyle())
                }
                group("Forget") {
                    Text("Deletes every habit Butler has learned, here and in Chrome. Saved workflows stay.")
                        .font(PanelFont.caption).foregroundStyle(ButlerTheme.muted)
                    Button("Forget what Butler learned") { Task { await viewModel.forgetAllHistory() } }
                        .buttonStyle(PrimaryButtonStyle(tone: ButlerTheme.record, foreground: ButlerTheme.onAccent))
                }
            }
            .padding(ButlerTheme.Space.md)
        }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(PanelFont.bodyMedium)
            content()
        }
    }
}

/// Every plan, approval, rejection and rollback, newest first.
struct ActivityView: View {
    @ObservedObject var viewModel: ButlerConsoleViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                if let record = viewModel.projectRecords.first(where: { $0.recordID != nil }), let id = record.recordID {
                    PanelRow(
                        title: "Undo the last update to \(record.project)",
                        subtitle: "Restores the copy saved before Butler wrote",
                        action: { Task { await viewModel.rollbackProjectRecord(id: id) } },
                        leading: { BeadThread(count: 2, live: false) }
                    )
                }
                SectionLabel(title: "Activity")
                if viewModel.auditEvents.isEmpty {
                    Text("Nothing yet.").font(PanelFont.body).foregroundStyle(ButlerTheme.muted).padding(.horizontal, 8)
                }
                ForEach(viewModel.auditEvents.reversed()) { event in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(event.summary).font(PanelFont.body).lineLimit(2)
                        Text(event.timestamp).font(PanelFont.caption).foregroundStyle(ButlerTheme.muted)
                    }
                    .padding(.horizontal, ButlerTheme.Space.sm)
                    .padding(.vertical, 4)
                }
            }
            .padding(ButlerTheme.Space.xs)
        }
    }
}

/// ⌘K: everyday switches and where to go next. Mirrors the popup's Actions list.
struct ActionsList: View {
    @ObservedObject var viewModel: ButlerConsoleViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ToggleRow(
                label: "Butler is on",
                isOn: Binding(get: { viewModel.butlerEnabled }, set: { v in Task { await viewModel.setButlerEnabled(v) } })
            )
            ToggleRow(
                label: "Learn my habits",
                description: "Stays on this Mac. Turning it off forgets them.",
                isOn: Binding(get: { viewModel.learningEnabled }, set: { v in Task { await viewModel.setLearningOptIn(v) } }),
                disabled: !viewModel.butlerEnabled
            )
            Divider().overlay(ButlerTheme.line).padding(.vertical, 4)
            action("Review a meeting note") { viewModel.startReview() }
            action("Activity and undo") { viewModel.open(.activity) }
            action("Settings") { viewModel.open(.settings) }
        }
        .padding(ButlerTheme.Space.xs)
    }

    private func action(_ title: String, perform: @escaping () -> Void) -> some View {
        PanelRow(title: title, action: perform, leading: { EmptyView() })
    }
}
