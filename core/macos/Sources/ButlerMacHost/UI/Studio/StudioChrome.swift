import ButlerCore
import SwiftUI

/// Studio sidebar: brand, workspace and system sections, and the local-by-default note.
struct StudioSidebar: View {
    @Binding var section: StudioSection
    let badge: (StudioSection) -> String?
    let onSelect: (StudioSection) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s2) {
            brand
            groupHeading("WORKSPACE")
            items(in: .workspace)
            groupHeading("SYSTEM").padding(.top, DesignTokens.Spacing.s4)
            items(in: .system)
            Spacer()
            localNote
        }
        .frame(width: DesignTokens.Size.sidebarWidth)
        .background(ButlerStyle.raised.opacity(0.55))
    }

    private var brand: some View {
        HStack(spacing: DesignTokens.Spacing.s3) {
            if let logo = BrandAssets.logo() {
                Image(nsImage: logo)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)
            } else {
                EnsoGlyph(size: 24)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text("Butler").font(ButlerStyle.heading)
                Text("WORKFLOW STUDIO")
                    .font(ButlerStyle.caption.weight(.medium))
                    .foregroundStyle(ButlerStyle.textSecondary)
                    .tracking(1.2)
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.s4)
        .padding(.top, DesignTokens.Spacing.s5)
        .padding(.bottom, DesignTokens.Spacing.s5)
    }

    private func groupHeading(_ title: String) -> some View {
        Text(title)
            .font(ButlerStyle.caption.weight(.semibold))
            .foregroundStyle(ButlerStyle.textSecondary)
            .tracking(1)
            .padding(.horizontal, DesignTokens.Spacing.s4)
    }

    private func items(in group: StudioSection.Group) -> some View {
        ForEach(StudioSection.allCases.filter { $0.group == group }) { item in
            ButlerSidebarItem(
                title: item.title,
                systemName: item.systemName,
                isSelected: section == item,
                badge: badge(item)
            ) {
                onSelect(item)
            }
        }
    }

    private var localNote: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s2) {
            Label("Local by default", systemImage: "lock.shield")
                .font(ButlerStyle.label)
                .foregroundStyle(ButlerStyle.accent)
            Text("Your notes, routines, and approvals stay on this Mac.")
                .font(ButlerStyle.caption)
                .foregroundStyle(ButlerStyle.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(DesignTokens.Spacing.s3)
        .background(ButlerStyle.accent.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.md, style: .continuous))
        .padding(DesignTokens.Spacing.s3)
    }
}

/// Studio top bar: breadcrumb, suggestion and Chrome status, pause control.
struct StudioTopBar: View {
    @ObservedObject var viewModel: ButlerConsoleViewModel
    let breadcrumb: String

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.s3) {
            Text(breadcrumb)
                .font(ButlerStyle.label)
                .foregroundStyle(ButlerStyle.textSecondary)
            Spacer()
            if viewModel.activeCandidate != nil {
                ButlerStatusPill(title: "1 suggestion", systemName: "sparkle", tone: .active)
            }
            ButlerStatusPill(
                title: viewModel.bridgeListening ? "Chrome connected" : "Chrome idle",
                systemName: viewModel.bridgeListening ? "link" : "link.slash",
                tone: viewModel.bridgeListening ? .success : .neutral
            )
            Button {
                Task { await viewModel.setButlerEnabled(!viewModel.butlerEnabled) }
            } label: {
                Label(
                    viewModel.butlerEnabled ? "Pause" : "Resume",
                    systemImage: viewModel.butlerEnabled ? "pause" : "play"
                )
            }
            .butlerButton(.ghost)
            .help(viewModel.butlerEnabled ? "Pause all Butler suggestions and learning" : "Resume Butler")
        }
        .padding(.horizontal, DesignTokens.Spacing.s5)
        .frame(minHeight: DesignTokens.Size.controlHeight + DesignTokens.Spacing.s4)
        .background(ButlerStyle.surface)
    }
}

/// Studio status bar: Butler state and the unapproved-write count.
struct StudioStatusBar: View {
    @ObservedObject var viewModel: ButlerConsoleViewModel

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.s2) {
            Circle()
                .fill(viewModel.butlerEnabled ? ButlerStyle.success : ButlerStyle.warning)
                .frame(width: DesignTokens.Spacing.s2, height: DesignTokens.Spacing.s2)
                .accessibilityHidden(true)
            Text(viewModel.statusBanner)
                .font(ButlerStyle.caption)
                .foregroundStyle(ButlerStyle.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(viewModel.statusBanner)
            Spacer()
            Text("0 unapproved writes")
                .font(ButlerStyle.caption.monospacedDigit())
                .foregroundStyle(ButlerStyle.textSecondary)
        }
        .padding(.horizontal, DesignTokens.Spacing.s5)
        .frame(minHeight: DesignTokens.Size.controlHeight)
        .background(ButlerStyle.surface)
        .accessibilityElement(children: .combine)
    }
}

/// Uppercase heading used by Settings cards.
struct SettingsHeading: View {
    let title: String
    let systemName: String

    var body: some View {
        Label(title, systemImage: systemName)
            .font(ButlerStyle.caption.weight(.semibold))
            .foregroundStyle(ButlerStyle.textSecondary)
            .tracking(0.8)
            .textCase(.uppercase)
    }
}
