import AppKit
import ApplicationServices
import Combine

/// Tracks whether Butler has Accessibility access, without ever triggering the system prompt.
/// The user grants access from System Settings after Butler explains why (task-uiux 5.1).
@MainActor
public final class AccessibilityPermission: ObservableObject {
    @Published public private(set) var isTrusted: Bool

    private static let settingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    )
    private var pollTask: Task<Void, Never>?

    public init() {
        isTrusted = AXIsProcessTrusted()
    }

    /// Opens the Accessibility list in Privacy & Security. Never called at launch.
    public func openSystemSettings() {
        guard let url = Self.settingsURL else { return }
        NSWorkspace.shared.open(url)
    }

    /// Re-checks once a second while something (onboarding, the status view) is watching.
    /// Revocation is noticed within one interval, which satisfies the 2 s requirement.
    public func startWatching() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    public func stopWatching() {
        pollTask?.cancel()
        pollTask = nil
    }

    public func refresh() {
        let trusted = AXIsProcessTrusted()
        if trusted != isTrusted { isTrusted = trusted }
    }
}
