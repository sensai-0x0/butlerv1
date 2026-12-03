import Foundation

/// The modifier state carried by one `flagsChanged` event. No key codes, no characters.
public struct ModifierSnapshot: Equatable, Sendable {
    public let control: Bool
    /// Any other modifier (Shift, Option, Command) is down.
    public let others: Bool
    /// Seconds, from the event's own timestamp.
    public let time: TimeInterval

    public init(control: Bool, others: Bool, time: TimeInterval) {
        self.control = control
        self.others = others
        self.time = time
    }
}

/// Recognises two clean Control taps (ADR-0025). Pure and clock-free: time comes from the events.
public struct DoubleControlDetector: Sendable {
    public struct Timing: Sendable {
        /// Longest a press may last and still count as a tap.
        public let maxHold: TimeInterval
        /// Longest gap between the first release and the second press.
        public let maxGap: TimeInterval

        public init(maxHold: TimeInterval, maxGap: TimeInterval) {
            self.maxHold = maxHold
            self.maxGap = maxGap
        }

        public static let standard = Timing(maxHold: 0.25, maxGap: 0.4)
    }

    private let timing: Timing
    private var pressedAt: TimeInterval?
    private var firstTapEndedAt: TimeInterval?
    private var secondPressInTime = false

    public init(timing: Timing = .standard) {
        self.timing = timing
    }

    /// Returns true exactly once, when the second tap is released.
    public mutating func observe(_ snapshot: ModifierSnapshot) -> Bool {
        if snapshot.others {
            reset()
            return false
        }
        if snapshot.control {
            guard pressedAt == nil else { return false }
            pressedAt = snapshot.time
            if let ended = firstTapEndedAt, snapshot.time - ended <= timing.maxGap {
                secondPressInTime = true
            } else {
                firstTapEndedAt = nil
                secondPressInTime = false
            }
            return false
        }
        guard let pressed = pressedAt else { return false }
        pressedAt = nil
        guard snapshot.time - pressed <= timing.maxHold else {
            reset()
            return false
        }
        if secondPressInTime {
            reset()
            return true
        }
        firstTapEndedAt = snapshot.time
        return false
    }

    private mutating func reset() {
        pressedAt = nil
        firstTapEndedAt = nil
        secondPressInTime = false
    }
}
