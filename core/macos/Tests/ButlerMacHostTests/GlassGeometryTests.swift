import CoreGraphics
import Testing
@testable import ButlerMacHostKit

/// The glass drops from the menu-bar mark, stays on screen, and Focus fills the screen.
struct GlassGeometryTests {
    let visible = CGRect(x: 0, y: 0, width: 1512, height: 944)

    @Test func dropsUnderTheMenuBarMarkWithItsRightEdgeAligned() {
        let rect = GlassGeometry.glassRect(size: CGSize(width: 380, height: 560), anchorMaxX: 1300,
                                           visible: visible, focus: false)
        #expect(rect.maxX == 1300)
        #expect(rect.maxY == 944 - GlassGeometry.gap)
        #expect(rect.width == 380)
    }

    @Test func staysOnScreenNearEitherEdge() {
        let right = GlassGeometry.glassRect(size: CGSize(width: 640, height: 560), anchorMaxX: 1510,
                                            visible: visible, focus: false)
        #expect(right.maxX <= visible.maxX - GlassSizing.margin)
        let left = GlassGeometry.glassRect(size: CGSize(width: 640, height: 560), anchorMaxX: 200,
                                           visible: visible, focus: false)
        #expect(left.minX >= visible.minX + GlassSizing.margin)
    }

    @Test func focusIsCentredInTheVisibleFrame() {
        let rect = GlassGeometry.glassRect(size: CGSize(width: 1488, height: 920), anchorMaxX: 1300,
                                           visible: visible, focus: true)
        #expect(rect == CGRect(x: 12, y: 12, width: 1488, height: 920))
    }

    @Test func theWindowCoversBothShapesPlusRoomForTheShadow() {
        let small = CGRect(x: 900, y: 380, width: 380, height: 560)
        let wide = CGRect(x: 640, y: 380, width: 640, height: 560)
        let frame = GlassGeometry.windowFrame(covering: [small, wide])
        #expect(frame.minX == 640 - GlassGeometry.shadowPad)
        #expect(frame.maxX == 1280 + GlassGeometry.shadowPad)
        #expect(frame.height == 560 + GlassGeometry.shadowPad * 2)
    }

    @Test func convertsScreenRectsToTopLeftWindowCoordinates() {
        let window = CGRect(x: 600, y: 340, width: 720, height: 640)
        let glass = CGRect(x: 640, y: 380, width: 640, height: 560)
        let local = GlassGeometry.local(glass, in: window)
        #expect(local == CGRect(x: 40, y: 40, width: 640, height: 560))
    }
}
