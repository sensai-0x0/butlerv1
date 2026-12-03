import SwiftUI

/// The enso presence mark, drawn as in the Glass & Enso system: an open ring at rest,
/// a closed ring with a dot when offering (one pulse when the bar opens), a wide amber gap when paused.
struct QuickBarPresenceMark: View {
    let presence: QuickBarPresence
    let presentation: Int
    let theme: QuickBarTheme

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    private var arc: CGFloat {
        switch presence {
        case .idle: 0.74
        case .offering: 1
        case .paused: 0.58
        }
    }

    private var color: Color {
        switch presence {
        case .idle: theme.palette.textSecondary
        case .offering: theme.palette.accent
        case .paused: theme.palette.warning
        }
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(theme.palette.accent, lineWidth: 1.5)
                .scaleEffect(pulse ? 1.9 : 1)
                .opacity(pulse ? 0 : (presence == .offering ? 0.6 : 0))
            Circle()
                .trim(from: 0, to: arc)
                .stroke(color, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                .rotationEffect(.degrees(-110))
            Circle()
                .fill(theme.palette.accent)
                .frame(width: 5, height: 5)
                .scaleEffect(presence == .offering ? 1 : 0)
        }
        .padding(2)
        .frame(width: 22, height: 22)
        .animation(theme.motion(theme.move, reduce: reduceMotion), value: presence)
        .onChange(of: presentation) { _, _ in replayPulse() }
        .onAppear(perform: replayPulse)
        .accessibilityHidden(true)
    }

    private func replayPulse() {
        guard presence == .offering, !reduceMotion else { return }
        pulse = false
        withAnimation(.easeOut(duration: 1.2)) { pulse = true }
    }
}
