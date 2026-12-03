import SwiftUI

/// The living presence mark. The enso is the only thing that moves on its own:
/// an open ring while listening, a near-closed ring that turns while Butler checks, a closed ring
/// with a dot that pulses once when it has an offer, a red ring that breathes while recording,
/// and a wide amber gap when paused. Reduce Motion keeps the shapes and drops the movement.
struct EnsoMark: View {
    let presence: EnsoPresence
    var size: CGFloat = 24

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 0 starts the ring at the mark; 1 is fully expanded and invisible (the resting state).
    @State private var pulse: CGFloat = 1

    private var lineWidth: CGFloat { max(1.6, size * 0.095) }

    private var color: Color {
        switch presence {
        case .listening: Glass.idle
        case .noticed: Glass.ink2
        case .offering: Glass.enso
        case .recording: Glass.record
        case .paused: Glass.amber
        }
    }

    private var hasDot: Bool { presence == .offering || presence == .recording }
    private var moves: Bool { !reduceMotion && (presence == .noticed || presence == .recording) }

    var body: some View {
        TimelineView(.animation(paused: !moves)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            ZStack {
                Circle()
                    .stroke(Glass.enso, lineWidth: 1.2)
                    .scaleEffect(1 + 0.9 * pulse)
                    .opacity(0.7 * (1 - pulse))
                Circle()
                    .trim(from: 0, to: presence.arc)
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-110 + spin(time)))
                    .opacity(breath(time))
                Circle()
                    .fill(color)
                    .frame(width: size * 0.22, height: size * 0.22)
                    .scaleEffect(hasDot ? 1 : 0.001)
                    .opacity(breath(time))
            }
            .padding(size * 0.12)
        }
        .frame(width: size, height: size)
        .animation(Glass.move(reduceMotion), value: presence)
        .onChange(of: presence) { _, next in if next == .offering { replayPulse() } }
        .onAppear { if presence == .offering { replayPulse() } }
        .accessibilityHidden(true)
    }

    /// A full turn every 1.6 s while noticing.
    private func spin(_ time: TimeInterval) -> Double {
        guard moves, presence == .noticed else { return 0 }
        return (time.truncatingRemainder(dividingBy: 1.6) / 1.6) * 360
    }

    /// Recording breathes between full and half strength every 2.4 s.
    private func breath(_ time: TimeInterval) -> Double {
        guard moves, presence == .recording else { return 1 }
        return 0.75 + 0.25 * cos(time / 2.4 * 2 * .pi)
    }

    private func replayPulse() {
        guard !reduceMotion else { return }
        pulse = 0
        // One frame at the mark first, so the expansion is animated rather than coalesced away.
        DispatchQueue.main.async {
            withAnimation(.easeOut(duration: 1.4)) { pulse = 1 }
        }
    }
}
