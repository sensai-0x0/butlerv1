import SwiftUI

/// Section heading used by Settings cards, in sentence case like every other Glass & Enso label.
struct SettingsHeading: View {
    let title: String
    let systemName: String

    var body: some View {
        Label(title, systemImage: systemName)
            .font(ButlerStyle.caption.weight(.semibold))
            .foregroundStyle(ButlerStyle.textSecondary)
            .accessibilityAddTraits(.isHeader)
    }
}
