import AppKit

/// Watches for two quick Control taps (ADR-0014).
///
/// The only file allowed a global event monitor, and only for `.flagsChanged`: it sees which
/// modifier keys are down and when, never key codes, characters, or any other event type.
/// Each event is reduced to a `ModifierSnapshot` at once and nothing is stored beyond the
/// detector's last two timestamps. Off by default; starts only when the user turned it on and
/// Accessibility is already granted. It never asks for the permission itself.
@MainActor
public final class DoubleControlMonitor {
    public enum Status: Equatable, Sendable {
        case off, active, needsAccessibility
    }

    public private(set) var status: Status = .off
    private var globalToken: Any?
    private var localToken: Any?
    private var detector = DoubleControlDetector()
    private let onDoubleTap: () -> Void

    public init(onDoubleTap: @escaping () -> Void) {
        self.onDoubleTap = onDoubleTap
    }

    /// Applies the user's setting. Returns what is now in effect.
    @discardableResult
    public func apply(enabled: Bool, accessibilityTrusted: Bool) -> Status {
        stop()
        guard enabled else { return status }
        guard accessibilityTrusted else {
            status = .needsAccessibility
            return status
        }
        globalToken = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let snapshot = Self.snapshot(of: event)
            MainActor.assumeIsolated { self?.observe(snapshot) }
        }
        localToken = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let snapshot = Self.snapshot(of: event)
            MainActor.assumeIsolated { self?.observe(snapshot) }
            return event
        }
        status = globalToken == nil ? .needsAccessibility : .active
        return status
    }

    public func stop() {
        if let globalToken { NSEvent.removeMonitor(globalToken) }
        if let localToken { NSEvent.removeMonitor(localToken) }
        globalToken = nil
        localToken = nil
        detector = DoubleControlDetector()
        status = .off
    }

    private func observe(_ snapshot: ModifierSnapshot) {
        if detector.observe(snapshot) { onDoubleTap() }
    }

    nonisolated private static func snapshot(of event: NSEvent) -> ModifierSnapshot {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let others = flags.intersection([.shift, .option, .command])
        return ModifierSnapshot(control: flags.contains(.control), others: !others.isEmpty, time: event.timestamp)
    }
}
