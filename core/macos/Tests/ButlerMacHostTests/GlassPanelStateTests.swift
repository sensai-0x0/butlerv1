import CoreGraphics
import Testing
@testable import ButlerMacHostKit

@MainActor
struct GlassPanelStateTests {
    @Test func navigatingClosesWhyAndReportsTheNewSize() {
        let state = GlassPanelState()
        var layouts = 0
        state.onLayoutChange = { layouts += 1 }
        state.setInspector(true)
        #expect(state.inspector)
        state.go(.routines)
        #expect(state.navigation.top == .routines)
        #expect(!state.inspector)
        #expect(layouts == 2)
    }

    @Test func whyOnlyOpensOnNow() {
        let state = GlassPanelState()
        state.go(.privacy)
        state.setInspector(true)
        #expect(!state.inspector)
    }

    @Test func leavingFocusReturnsFromStudioTools() {
        let state = GlassPanelState()
        state.toggleFocus()
        state.jump(to: .studio(.activity))
        #expect(state.focus)
        state.toggleFocus()
        #expect(!state.focus)
        #expect(state.navigation.top == .now)
    }

    @Test func studioToolsOpenFocus() {
        let state = GlassPanelState()
        state.go(.studio(.workflow))
        #expect(state.focus)
        #expect(state.navigation.top == .studio(.workflow))
    }

    @Test func confirmingASheetRunsItsActionOnce() {
        let state = GlassPanelState()
        var ran = 0
        state.present(GlassSheet(title: "Delete everything?", message: "Gone for good.", confirmTitle: "Delete",
                                 tone: .danger) { ran += 1 })
        #expect(state.sheet != nil)
        state.confirmSheet()
        state.confirmSheet()
        #expect(ran == 1)
        #expect(state.sheet == nil)
    }

    @Test func cancellingASheetDoesNothing() {
        let state = GlassPanelState()
        var ran = false
        state.present(GlassSheet(title: "Turn on?", message: "", confirmTitle: "Turn on", tone: .primary) { ran = true })
        state.dismissSheet()
        #expect(!ran)
        #expect(state.sheet == nil)
    }

    @Test func undoRunsAndHidesTheToast() {
        let state = GlassPanelState()
        var undone = false
        state.showToast("Forgot routine") { undone = true }
        #expect(state.toast?.text == "Forgot routine")
        #expect(state.toast?.canUndo == true)
        state.undoToast()
        #expect(undone)
        #expect(state.toast == nil)
    }

    @Test func resetReturnsToNow() {
        let state = GlassPanelState()
        state.go(.routines)
        state.go(.routine("r1"))
        state.reset()
        #expect(state.navigation.path == [.now])
        #expect(!state.inspector)
        #expect(state.sheet == nil)
    }

    @Test func desiredSizeFollowsTheTopView() {
        let state = GlassPanelState()
        let screen = CGSize(width: 1512, height: 944)
        #expect(state.desiredSize(screen: screen, running: false).width == 380)
        state.go(.goals)
        #expect(state.desiredSize(screen: screen, running: false).width == 640)
    }
}
