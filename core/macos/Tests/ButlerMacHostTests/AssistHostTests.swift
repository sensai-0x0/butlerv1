import AppKit
import ButlerCore
@testable import ButlerMacHostKit
import Foundation
import Testing

private func freshDefaults() -> UserDefaults {
    let name = "butler.tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

@Suite("Selection assistant host (task-uiux 2.2, 5.5, 6.1)")
@MainActor
struct AssistHostTests {
    @Test("apps start disabled and onboarding enables only the chosen starter apps")
    func appPolicyDefaults() {
        let policy = AppPolicy(defaults: freshDefaults())
        #expect(!policy.isEnabled(bundleID: "com.apple.Notes"))
        #expect(!policy.onboarded)
        policy.completeOnboarding(enabling: ["com.apple.Notes", "com.apple.mail"])
        #expect(policy.onboarded)
        #expect(policy.isEnabled(bundleID: "com.apple.Notes"))
        #expect(!policy.isEnabled(bundleID: "com.apple.TextEdit"))
        #expect(policy.isSupported(bundleID: "com.apple.TextEdit"))
    }

    @Test("password managers can never be enabled")
    func appPolicyDenylist() {
        let policy = AppPolicy(defaults: freshDefaults())
        policy.setEnabled(true, bundleID: "com.1password.1password")
        #expect(!policy.isEnabled(bundleID: "com.1password.1password"))
    }

    @Test("app choices persist across instances")
    func appPolicyPersists() {
        let defaults = freshDefaults()
        AppPolicy(defaults: defaults).setEnabled(true, bundleID: "com.apple.TextEdit")
        #expect(AppPolicy(defaults: defaults).isEnabled(bundleID: "com.apple.TextEdit"))
    }

    @Test("hotkey defaults to Option-Space and falls back in a fixed order")
    func hotkeyOrder() {
        let defaults = freshDefaults()
        #expect(HotkeyPreference.preferred(defaults) == .optionSpace)
        #expect(HotkeyPreference.attemptOrder(preferred: .optionSpace) == [.optionSpace, .controlSpace, .commandShiftB])
        HotkeyPreference.setPreferred(.commandShiftB, defaults)
        #expect(HotkeyPreference.preferred(defaults) == .commandShiftB)
        #expect(HotkeyPreference.attemptOrder(preferred: .commandShiftB).first == .commandShiftB)
    }

    @Test("the selection model is on-device only")
    func modelIsLocal() {
        #expect(OnDeviceModelClient().privacy == .localOnly)
        #expect(!OnDeviceModelClient().privacy.allowsOffDevice)
    }

    @Test("generated palette resolves in light and dark appearances")
    func paletteResolves() {
        for appearanceName in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = NSAppearance(named: appearanceName)!
            appearance.performAsCurrentDrawingAppearance {
                let color = DesignTokens.Palette.accent.usingColorSpace(.sRGB)
                #expect(color != nil)
            }
        }
        #expect(DesignTokens.Size.minTarget >= 28)
        #expect(DesignTokens.Motion.fast == 0.12)
    }
}
