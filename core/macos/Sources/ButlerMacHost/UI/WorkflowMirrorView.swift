import ButlerCore
import SwiftUI

/// Workflow Mirror: the review and library panel, in the same shape as the Chrome popup.
/// Header (mark + what Butler is doing), one screen, then the action bar.
public struct WorkflowMirrorView: View {
    @ObservedObject public var viewModel: ButlerConsoleViewModel

    public init(viewModel: ButlerConsoleViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(ButlerTheme.line)
            ZStack(alignment: .top) {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                if viewModel.actionsOpen {
                    ActionsList(viewModel: viewModel)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .background(ButlerTheme.surface)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.28, dampingFraction: 0.86), value: viewModel.actionsOpen)
            FooterBar(
                connected: viewModel.chromeConnected,
                statusText: statusText,
                primaryHint: primaryHint,
                actionsOpen: viewModel.actionsOpen,
                onToggleActions: { viewModel.actionsOpen.toggle() }
            )
        }
        .frame(width: ButlerTheme.Panel.macWidth, height: ButlerTheme.Panel.macHeight)
        .background(ButlerTheme.surface)
        .foregroundStyle(ButlerTheme.ink)
    }

    private var header: some View {
        HStack(spacing: ButlerTheme.Space.sm) {
            BrandMarkView()
            StatusPill(state: pillState)
            Spacer()
            if viewModel.screen != .home {
                Button("Back") { viewModel.open(.home) }
                    .buttonStyle(QuietButtonStyle())
                    .keyboardShortcut("[", modifiers: .command)
            }
        }
        .padding(.horizontal, ButlerTheme.Space.md)
        .frame(height: 46)
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.screen {
        case .home: HomeView(viewModel: viewModel)
        case .review: ReviewView(viewModel: viewModel)
        case .settings: SettingsView(viewModel: viewModel)
        case .activity: ActivityView(viewModel: viewModel)
        }
    }

    private var pillState: StatusPill.State {
        guard viewModel.butlerEnabled else { return .paused }
        guard let activity = viewModel.chromeActivity else { return .idle }
        return activity.mode == .building ? .building(steps: activity.recordingSteps) : .listening
    }

    private var statusText: String {
        if !viewModel.bridgeListening { return "Bridge is off" }
        return viewModel.chromeConnected ? "Synced with Chrome" : "Chrome not connected"
    }

    private var primaryHint: String? {
        guard !viewModel.actionsOpen else { return nil }
        switch viewModel.screen {
        case .home: return viewModel.activeCandidate == nil ? nil : "Review"
        case .review:
            switch viewModel.reviewPhase {
            case .note: return "Prepare update"
            case .changes: return "Approve and write"
            case .done: return "Done"
            }
        case .settings, .activity: return nil
        }
    }
}

struct BrandMarkView: View {
    var body: some View {
        Group {
            if let logo = BrandAssets.logo() {
                Image(nsImage: logo).resizable().interpolation(.high)
            } else {
                Enso().scaleEffect(2)
            }
        }
        .frame(width: 20, height: 20)
        .padding(2)
        .background(Circle().fill(ButlerTheme.plate))
        .accessibilityHidden(true)
    }
}

enum RelativeTime {
    static func string(fromMs thenMs: Int64, nowMs: Int64) -> String {
        let delta = max(0, nowMs - thenMs)
        if delta < 60_000 { return "Just now" }
        if delta < 3_600_000 { return "\(delta / 60_000) min ago" }
        return "\(delta / 3_600_000) h ago"
    }
}
