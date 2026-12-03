import ButlerCore
import SwiftUI

/// Every consent in one place, each with its consequence in plain words. Turning something on that
/// sends data asks first; deleting asks first; turning things off is immediate.
struct GlassPrivacyView: View {
    let services: GlassServices
    @ObservedObject var state: GlassPanelState
    @ObservedObject var console: ButlerConsoleViewModel
    @ObservedObject var policy: AppPolicy
    @ObservedObject var supervisor: SupervisorController

    init(services: GlassServices) {
        self.services = services
        state = services.state
        console = services.console
        policy = services.assist.policy
        supervisor = services.supervisor
    }

    var body: some View {
        VStack(spacing: 0) {
            GlassViewHeader(backTitle: state.navigation.backTitle, title: "Privacy & sites", onBack: state.back)
            ScrollView {
                VStack(spacing: 0) {
                    GlassToggleRow(title: "Learn my usual next file",
                                   detail: "Learns which file you open after a save. Never reads what’s inside.",
                                   isOn: learningBinding(console: console, state: state))
                    GlassToggleRow(title: "Use cloud models",
                                   detail: "Off by default. Sends only a request you make.",
                                   isOn: cloudBinding)
                    GlassToggleRow(title: "Supervisor",
                                   detail: console.cloudInferenceEnabled
                                       ? "Reviews how Butler behaves and proposes changes. You approve each one with Touch ID."
                                       : "Needs cloud models first.",
                                   isOn: $supervisor.enabled,
                                   disabled: !console.cloudInferenceEnabled)
                    GlassHairline().padding(.top, 4)
                    GlassSectionLabel(text: "Apps Butler can see")
                    ForEach(appRows, id: \.id) { app in
                        HStack {
                            Text(app.name).font(Glass.rowTitle).foregroundStyle(Glass.ink)
                            Spacer()
                            GlassSwitch(label: "Butler in \(app.name)", isOn: Binding(
                                get: { policy.isEnabled(bundleID: app.id) },
                                set: { policy.setEnabled($0, bundleID: app.id) }
                            ), disabled: SensitivityClassifier().isDeniedApp(app.id))
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                    }
                    Text("Chrome sites are granted from the Chrome extension.")
                        .font(Glass.status).foregroundStyle(Glass.ink2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                    GlassHairline().padding(.top, 4)
                    HStack {
                        Button("Delete everything Butler learned", action: askWipe).glassButton(.dangerText)
                        Spacer()
                        Button("More settings") { state.go(.studio(.settings)) }.glassButton(.link)
                            .padding(.trailing, 6)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                }
            }
        }
        .task { await console.refreshCloudInferenceState() }
    }

    private var appRows: [AppPolicy.StarterApp] {
        let starters = AppPolicy.starterApps
        let extra = policy.enabledBundleIDs
            .filter { id in !starters.contains { $0.id == id } }
            .sorted()
            .map { AppPolicy.StarterApp(id: $0, name: $0) }
        return starters + extra
    }

    private var cloudBinding: Binding<Bool> {
        Binding(
            get: { console.cloudInferenceEnabled },
            set: { next in
                if next {
                    state.present(GlassSheet(
                        title: "Use cloud models?",
                        message: "Butler sends only the text of a request you make, and forgets the key after each call. Learning and your files stay on this Mac. You can turn this off at any time.",
                        confirmTitle: "Turn on", cancelTitle: "Keep off", tone: .primary
                    ) { [console, state] in
                        Task { await console.setCloudInferenceEnabled(true) }
                        state.showToast("Cloud models on")
                    })
                } else {
                    Task { await console.setCloudInferenceEnabled(false) }
                    state.showToast("Cloud models off")
                }
            }
        )
    }

    private func askWipe() {
        state.present(GlassSheet(
            title: "Delete everything Butler learned?",
            message: "Removes every learned habit and its history from this Mac and turns learning off. Built-in suggestions keep working. This can’t be undone.",
            confirmTitle: "Delete everything", tone: .danger
        ) { [console, state] in
            Task { await console.forgetAllHistory() }
            state.showToast("Deleted everything Butler learned")
        })
    }
}
