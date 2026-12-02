import AppKit
import ButlerCore
import Foundation
import SwiftUI

/// The full Butler studio: sidebar, top bar, one section at a time, and a status bar.
/// Each section lives in `UI/Studio/` (or `UI/Goals/`); navigation rules live in `StudioNavigation`.
public struct ButlerConsoleView: View {
    @ObservedObject public var viewModel: ButlerConsoleViewModel

    @State private var section: StudioSection = .workflow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(viewModel: ButlerConsoleViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        HStack(spacing: 0) {
            StudioSidebar(section: $section, badge: badge(for:), onSelect: select(_:))
            Divider().overlay(ButlerStyle.line)
            VStack(spacing: 0) {
                StudioTopBar(
                    viewModel: viewModel,
                    breadcrumb: StudioNavigation.breadcrumb(section: section, tab: viewModel.selectedTab)
                )
                Divider().overlay(ButlerStyle.line)
                ScrollView {
                    content
                        .animation(reduceMotion ? nil : ButlerStyle.animation(DesignTokens.Motion.base), value: section)
                        .animation(reduceMotion ? nil : ButlerStyle.animation(DesignTokens.Motion.base), value: viewModel.selectedTab)
                        .padding(.horizontal, DesignTokens.Spacing.s6)
                        .padding(.vertical, DesignTokens.Spacing.s5)
                        .frame(maxWidth: DesignTokens.Size.contentMaxWidth, alignment: .leading)
                        .frame(maxWidth: .infinity)
                }
                .background(ButlerStyle.surface)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if section == .goals { GoalMessageBar(goals: viewModel.goals) }
                }
                Divider().overlay(ButlerStyle.line)
                StudioStatusBar(viewModel: viewModel)
            }
        }
        .frame(
            minWidth: DesignTokens.Size.consoleMinWidth,
            minHeight: DesignTokens.Size.consoleMinHeight
        )
        .background(ButlerStyle.surface)
        .onChange(of: viewModel.selectedTab) { _, tab in
            section = StudioNavigation.section(afterTabChange: tab, current: section)
        }
        .onChange(of: viewModel.studioSectionRequest) { _, requested in
            guard let requested else { return }
            section = requested
            viewModel.studioSectionRequest = nil
        }
    }

    @ViewBuilder private var content: some View {
        switch section {
        case .workflow: WorkflowSection(viewModel: viewModel)
        case .reflection: ActiveReflectionView(viewModel: viewModel)
        case .goals: GoalsSection(goals: viewModel.goals)
        case .library:
            LibrarySection(viewModel: viewModel) { blueprint in
                section = .goals
                viewModel.goals.requestStart(blueprintID: blueprint.id)
            }
        case .activity: ActivitySection(viewModel: viewModel)
        case .settings: SettingsSection(viewModel: viewModel)
        }
    }

    private func select(_ next: StudioSection) {
        section = next
        viewModel.selectedTab = StudioNavigation.tab(selecting: next, current: viewModel.selectedTab)
    }

    private func badge(for item: StudioSection) -> String? {
        switch item {
        case .workflow: viewModel.activeCandidate == nil ? nil : "1"
        case .activity: viewModel.auditEvents.isEmpty ? nil : String(viewModel.auditEvents.count)
        case .goals: viewModel.goals.enabled && viewModel.goals.decisionCount > 0 ? String(viewModel.goals.decisionCount) : nil
        case .reflection, .library, .settings: nil
        }
    }
}
