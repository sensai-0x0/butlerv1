import ButlerCore
import Combine
import Foundation

/// Which apps Butler may observe (task-uiux 5.5). Apps start disabled except the starter set
/// the user accepts during onboarding. Stored locally in UserDefaults, never synced.
@MainActor
public final class AppPolicy: ObservableObject {
    public struct StarterApp: Identifiable, Sendable {
        public let id: String
        public let name: String
    }

    public static let starterApps: [StarterApp] = [
        StarterApp(id: "com.apple.Notes", name: "Notes"),
        StarterApp(id: "com.apple.mail", name: "Mail"),
        StarterApp(id: "com.apple.TextEdit", name: "TextEdit"),
        StarterApp(id: "com.apple.iWork.Pages", name: "Pages")
    ]

    private static let enabledKey = "butler.apps.enabled"
    private static let onboardedKey = "butler.apps.onboarded"

    @Published public private(set) var enabledBundleIDs: Set<String>
    @Published public private(set) var onboarded: Bool

    private let defaults: UserDefaults
    private let classifier = SensitivityClassifier()

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.stringArray(forKey: Self.enabledKey)
        self.enabledBundleIDs = Set(stored ?? [])
        self.onboarded = defaults.bool(forKey: Self.onboardedKey)
    }

    /// Supported apps raise confidence; the starter set is what Butler is tuned for.
    public func isSupported(bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return Self.starterApps.contains { $0.id == bundleID }
    }

    /// Password managers are never observed, whatever the user enabled.
    public func isEnabled(bundleID: String?) -> Bool {
        guard let bundleID, !classifier.isDeniedApp(bundleID) else { return false }
        return enabledBundleIDs.contains(bundleID)
    }

    public func setEnabled(_ enabled: Bool, bundleID: String) {
        var next = enabledBundleIDs
        if enabled {
            guard !classifier.isDeniedApp(bundleID) else { return }
            next.insert(bundleID)
        } else {
            next.remove(bundleID)
        }
        enabledBundleIDs = next
        defaults.set(Array(next).sorted(), forKey: Self.enabledKey)
    }

    /// Accepts the onboarding choice of starter apps.
    public func completeOnboarding(enabling bundleIDs: [String]) {
        bundleIDs.forEach { setEnabled(true, bundleID: $0) }
        onboarded = true
        defaults.set(true, forKey: Self.onboardedKey)
    }
}
