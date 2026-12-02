import AppKit
import ApplicationServices
import ButlerCore
import os

private let axLogger = Logger(subsystem: "com.metacogna.butler", category: "accessibility")

/// A settled selection, ready to be offered. Holds the element so Apply can write back.
public struct SelectionSnapshot: Sendable {
    public let context: ContextObject
    /// Anchor in AppKit (bottom-left origin) screen coordinates.
    public let anchor: CGRect?
    public let element: AXElement
    public let range: CFRange
    public let pid: pid_t
}

public enum SelectionRead: Sendable {
    case none
    case sensitive
    case selection(SelectionSnapshot)
}

/// Observes only the frontmost app through Accessibility notifications (task-uiux 4.1).
/// No global event monitors, no system-wide element, no whole-tree walks: it reads the
/// focused element's selection after it settles, off the main thread, with a 100 ms timeout.
@MainActor
public final class AccessibilityReader {
    public nonisolated static let settleInterval: Duration = .milliseconds(300)
    public nonisolated static let maxSelectionCharacters = 20_000

    public var onSelection: ((SelectionRead) -> Void)?
    public var onContextChanged: (() -> Void)?
    public var onTyping: (() -> Void)?

    private let policy: AppPolicy
    private let queue = DispatchQueue(label: "com.metacogna.butler.ax", qos: .userInitiated)
    private var observer: AXObserver?
    private var observedApp: NSRunningApplication?
    private var activationToken: NSObjectProtocol?
    private var settleTask: Task<Void, Never>?
    private var generation = 0

    public init(policy: AppPolicy) {
        self.policy = policy
    }

    public func start() {
        guard activationToken == nil else { return }
        activationToken = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.attach(to: app) }
        }
        attach(to: NSWorkspace.shared.frontmostApplication)
    }

    public func stop() {
        if let activationToken { NSWorkspace.shared.notificationCenter.removeObserver(activationToken) }
        activationToken = nil
        detach()
    }

    /// Re-attaches after permission is granted or the app policy changes.
    public func refresh() {
        attach(to: NSWorkspace.shared.frontmostApplication)
    }

    private func attach(to app: NSRunningApplication?) {
        detach()
        onContextChanged?()
        guard AXIsProcessTrusted(), let app, app.bundleIdentifier != Bundle.main.bundleIdentifier,
              policy.isEnabled(bundleID: app.bundleIdentifier) else { return }

        var created: AXObserver?
        let status = AXObserverCreate(app.processIdentifier, axCallback, &created)
        guard status == .success, let created else {
            axLogger.debug("AXObserverCreate failed with status \(status.rawValue)")
            return
        }
        let element = AXElement.application(pid: app.processIdentifier)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for name in [kAXSelectedTextChangedNotification, kAXFocusedUIElementChangedNotification, kAXValueChangedNotification] {
            AXObserverAddNotification(created, element.raw, name as CFString, refcon)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .defaultMode)
        observer = created
        observedApp = app
    }

    private func detach() {
        settleTask?.cancel()
        generation += 1
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        observer = nil
        observedApp = nil
    }

    fileprivate func handle(notification: String) {
        switch notification {
        case kAXSelectedTextChangedNotification:
            scheduleSettledRead()
        case kAXFocusedUIElementChangedNotification:
            settleTask?.cancel()
            onContextChanged?()
        case kAXValueChangedNotification:
            onTyping?()
        default:
            break
        }
    }

    /// "Settled" means no further selection change for `settleInterval` (D5): never mid-drag.
    private func scheduleSettledRead() {
        settleTask?.cancel()
        generation += 1
        let expected = generation
        guard let app = observedApp else { return }
        let input = ReadInput(
            pid: app.processIdentifier,
            appName: app.localizedName ?? "this app",
            bundleID: app.bundleIdentifier,
            supported: policy.isSupported(bundleID: app.bundleIdentifier),
            primaryHeight: NSScreen.screens.first?.frame.height ?? 0
        )
        settleTask = Task { [weak self, queue] in
            try? await Task.sleep(for: Self.settleInterval)
            guard !Task.isCancelled else { return }
            let result = await withCheckedContinuation { continuation in
                queue.async { continuation.resume(returning: SelectionReading.read(input)) }
            }
            guard let self, !Task.isCancelled, expected == self.generation else { return }
            self.onSelection?(result)
        }
    }
}

struct ReadInput: Sendable {
    let pid: pid_t
    let appName: String
    let bundleID: String?
    let supported: Bool
    let primaryHeight: CGFloat
}

private func axCallback(_: AXObserver, _: AXUIElement, notification: CFString, refcon: UnsafeMutableRawPointer?) {
    guard let refcon else { return }
    let reader = Unmanaged<AccessibilityReader>.fromOpaque(refcon).takeUnretainedValue()
    let name = notification as String
    // Observer sources are added to the main run loop, so this runs on the main thread.
    MainActor.assumeIsolated { reader.handle(notification: name) }
}
