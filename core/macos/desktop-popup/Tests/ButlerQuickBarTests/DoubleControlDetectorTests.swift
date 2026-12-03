import Testing
@testable import ButlerQuickBar

/// ADR-0014: two clean Control taps, each held under 250 ms, the second starting within 400 ms.
struct DoubleControlDetectorTests {
    private func run(_ events: [(Bool, Bool, Double)]) -> [Bool] {
        var detector = DoubleControlDetector()
        return events.map { control, others, time in
            detector.observe(ModifierSnapshot(control: control, others: others, time: time))
        }
    }

    @Test func twoQuickTapsFireOnce() {
        let fired = run([(true, false, 0.00), (false, false, 0.08), (true, false, 0.25), (false, false, 0.32)])
        #expect(fired == [false, false, false, true])
    }

    @Test func slowSecondTapDoesNotFireButStartsANewPair() {
        let fired = run([
            (true, false, 0.00), (false, false, 0.08),
            (true, false, 0.70), (false, false, 0.78),
            (true, false, 0.95), (false, false, 1.02)
        ])
        #expect(fired == [false, false, false, false, false, true])
    }

    @Test func holdingControlIsNotATap() {
        let fired = run([(true, false, 0.00), (false, false, 0.40), (true, false, 0.50), (false, false, 0.55)])
        #expect(fired == [false, false, false, false])
    }

    @Test func anotherModifierCancelsThePair() {
        let fired = run([
            (true, false, 0.00), (false, false, 0.08),
            (true, true, 0.15), (false, false, 0.20),
            (true, false, 0.30), (false, false, 0.36)
        ])
        #expect(fired == [false, false, false, false, false, false])
    }

    @Test func tripleTapFiresOnlyOnce() {
        let fired = run([
            (true, false, 0.00), (false, false, 0.06),
            (true, false, 0.15), (false, false, 0.21),
            (true, false, 0.30), (false, false, 0.36)
        ])
        #expect(fired.filter { $0 }.count == 1)
        #expect(fired[3])
    }

    @Test func releaseWithoutPressIsIgnored() {
        #expect(run([(false, false, 0.0), (false, false, 0.1)]) == [false, false])
    }

    @Test func customTimingIsRespected() {
        var detector = DoubleControlDetector(timing: .init(maxHold: 0.1, maxGap: 0.2))
        let results = [(true, 0.0), (false, 0.15), (true, 0.2), (false, 0.25)].map {
            detector.observe(ModifierSnapshot(control: $0.0, others: false, time: $0.1))
        }
        #expect(results == [false, false, false, false])
    }
}
