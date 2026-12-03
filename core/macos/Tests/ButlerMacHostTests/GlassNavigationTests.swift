import CoreGraphics
import Testing
@testable import ButlerMacHostKit

/// Glass & Enso panel: where each view sits, how wide the glass is, and what the enso says.
struct GlassNavigationTests {
    @Test func startsOnNow() {
        let nav = GlassNavigation()
        #expect(nav.path == [.now])
        #expect(nav.top == .now)
        #expect(nav.backTitle == nil)
    }

    @Test func goingDeeperStacksAndBackReturns() {
        let nav = GlassNavigation().pushing(.routines).pushing(.routine("r1"))
        #expect(nav.path == [.now, .routines, .routine("r1")])
        #expect(nav.direction == .forward)
        #expect(nav.backTitle == "Routines")
        let back = nav.goingBack()
        #expect(back.path == [.now, .routines])
        #expect(back.direction == .backward)
        #expect(back.goingBack().goingBack().path == [.now])
    }

    @Test func aSectionAlwaysStartsFromNow() {
        let nav = GlassNavigation().pushing(.routines).pushing(.routine("r1")).pushing(.privacy)
        #expect(nav.path == [.now, .privacy])
    }

    @Test func sidebarJumpsKeepDirectionByOrder() {
        let atPrivacy = GlassNavigation().jumping(to: .privacy)
        #expect(atPrivacy.path == [.now, .privacy])
        let toRoutines = atPrivacy.jumping(to: .routines)
        #expect(toRoutines.direction == .backward)
        #expect(toRoutines.jumping(to: .now).path == [.now])
        #expect(toRoutines.jumping(to: .studio(.activity)).direction == .forward)
    }

    @Test func leavingFocusDropsStudioSections() {
        let nav = GlassNavigation().jumping(to: .studio(.workflow))
        #expect(nav.leavingFocus().path == [.now])
        let routines = GlassNavigation().pushing(.routines)
        #expect(routines.leavingFocus().path == [.now, .routines])
    }

    @Test func compactGrowsForWhyAndForWideWork() {
        let screen = CGSize(width: 1512, height: 944)
        let compact = GlassSizing.size(route: .now, inspector: false, focus: false, running: false, screen: screen)
        #expect(compact == CGSize(width: 380, height: 560))
        let why = GlassSizing.size(route: .now, inspector: true, focus: false, running: false, screen: screen)
        #expect(why.width == 660)
        let goals = GlassSizing.size(route: .goals, inspector: false, focus: false, running: false, screen: screen)
        #expect(goals.width == 640)
        let run = GlassSizing.size(route: .routines, inspector: false, focus: false, running: true, screen: screen)
        #expect(run.width == 640)
        let wideWhy = GlassSizing.size(route: .goals, inspector: true, focus: false, running: false, screen: screen)
        #expect(wideWhy.width == 640)
    }

    @Test func focusFillsTheScreenWithAMargin() {
        let size = GlassSizing.size(route: .now, inspector: false, focus: true, running: false,
                                    screen: CGSize(width: 1512, height: 944))
        #expect(size == CGSize(width: 1488, height: 920))
    }

    @Test func compactNeverExceedsASmallScreen() {
        let size = GlassSizing.size(route: .goals, inspector: false, focus: false, running: false,
                                    screen: CGSize(width: 600, height: 500))
        #expect(size.width <= 576)
        #expect(size.height <= 476)
    }

    @Test func nowHugsItsContentWithinLimits() {
        let screen = CGSize(width: 1512, height: 944)
        let quiet = GlassSizing.size(route: .now, inspector: false, focus: false, running: false, screen: screen,
                                     fitHeight: 250)
        #expect(quiet.height == 250 + DesignTokens.Size.glassHeaderHeight + 1)
        let tiny = GlassSizing.size(route: .now, inspector: false, focus: false, running: false, screen: screen,
                                    fitHeight: 80)
        #expect(tiny.height == GlassSizing.minHeight)
        let tall = GlassSizing.size(route: .now, inspector: false, focus: false, running: false, screen: screen,
                                    fitHeight: 900)
        #expect(tall.height == DesignTokens.Size.glassHeight)
    }

    @Test func whyNeedsRoomForItsEvidence() {
        let size = GlassSizing.size(route: .now, inspector: true, focus: false, running: false,
                                    screen: CGSize(width: 1512, height: 944), fitHeight: 200)
        #expect(size.height == GlassSizing.inspectorMinHeight)
    }

    @Test func otherViewsKeepTheFullHeight() {
        let size = GlassSizing.size(route: .routines, inspector: false, focus: false, running: false,
                                    screen: CGSize(width: 1512, height: 944), fitHeight: 200)
        #expect(size.height == DesignTokens.Size.glassHeight)
    }

    @Test func presenceFollowsPriority() {
        #expect(EnsoPresence.resolve(paused: true, recording: true, offering: true, noticing: true) == .paused)
        #expect(EnsoPresence.resolve(paused: false, recording: true, offering: true, noticing: true) == .recording)
        #expect(EnsoPresence.resolve(paused: false, recording: false, offering: true, noticing: true) == .offering)
        #expect(EnsoPresence.resolve(paused: false, recording: false, offering: false, noticing: true) == .noticed)
        #expect(EnsoPresence.resolve(paused: false, recording: false, offering: false, noticing: false) == .listening)
    }

    @Test func presenceSaysWhatItMeans() {
        #expect(EnsoPresence.listening.status == "Listening")
        #expect(EnsoPresence.offering.status == "1 suggestion")
        #expect(EnsoPresence.paused.status == "Paused. Nothing is observed.")
        #expect(EnsoPresence.listening.arc == 0.74)
        #expect(EnsoPresence.offering.arc == 1)
        #expect(EnsoPresence.paused.arc == 0.58)
    }
}
