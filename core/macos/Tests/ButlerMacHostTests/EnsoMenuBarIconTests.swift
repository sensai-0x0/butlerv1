import AppKit
import Testing
@testable import ButlerMacHostKit

/// The menu-bar mark is the same enso as the panel: template while quiet, enso green when offering.
@MainActor
struct EnsoMenuBarIconTests {
    @Test func quietStatesAreTemplatesSoTheMenuBarTintsThem() {
        #expect(EnsoMenuBarIcon.image(for: .listening).isTemplate)
        #expect(EnsoMenuBarIcon.image(for: .paused).isTemplate)
    }

    @Test func anOfferIsDrawnInEnsoGreen() {
        #expect(!EnsoMenuBarIcon.image(for: .offering).isTemplate)
    }

    @Test func fitsTheMenuBar() {
        let image = EnsoMenuBarIcon.image(for: .listening)
        #expect(image.size == NSSize(width: 18, height: 18))
        #expect(image.accessibilityDescription == "Butler")
    }
}
