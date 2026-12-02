import ButlerCore
import SwiftUI

/// Goals section of the Studio. Placeholder until the Guided Goals workspace (G6) lands.
struct GoalsSection: View {
    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.s5) {
            ButlerSectionHeader(
                title: "From intention to outcome.",
                subtitle: "Pick a blueprint, answer a few questions, and approve a plan. Butler tracks every stage and document; you make every decision."
            )
            ButlerEmptyState(
                systemName: "flag.checkered",
                title: "No goals yet",
                message: "Guided Goals is being built. Blueprints will appear in Library."
            )
        }
    }
}
