import CoreGraphics
import Testing
import LedgeCore
@testable import LedgeMac

@Suite struct WindowsSnapGeometryTests {
    private let h = WindowsTestFixtures.primaryHeight
    private let main = WindowsTestFixtures.mainScreen
    private let left = WindowsTestFixtures.leftScreen
    private let above = WindowsTestFixtures.aboveScreen

    @Test func testLeftHalfOnMainUsesVisibleFrame() {
        let r = WindowsSnapGeometry.axRect(
            fractions: CGRect(x: 0, y: 0, width: 0.5, height: 1),
            screen: main,
            primaryHeight: h
        )
        #expect(r == CGRect(x: 0, y: 32, width: 756, height: 950))
    }

    @Test func testRightHalfOnLeftDisplayHasNegativeOrigin() {
        let r = WindowsSnapGeometry.axRect(
            fractions: CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5),
            screen: left,
            primaryHeight: h
        )
        #expect(r == CGRect(x: -1280, y: -433, width: 1280, height: 708))
    }

    @Test func testFullOnDisplayAboveMainHasNegativeY() {
        let r = WindowsSnapGeometry.axRect(
            fractions: CGRect(x: 0, y: 0, width: 1, height: 1),
            screen: above,
            primaryHeight: h
        )
        #expect(r == CGRect(x: 0, y: -1055, width: 1920, height: 1055))
    }

    @Test func testAxFrameOfAboveDisplay() {
        let r = WindowsSnapGeometry.axFrame(of: above, primaryHeight: h)
        #expect(r == CGRect(x: 0, y: -1080, width: 1920, height: 1080))
    }

    @Test func testScaleFactorDoesNotChangeResult() {
        // ScreenInfo operates purely in logical Cocoa/AX points independent of Retina scale.
        let replica = ScreenInfo(
            id: 99,
            name: "main",
            frame: main.frame,
            visibleFrame: main.visibleFrame,
            isMain: main.isMain
        )
        let f = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        #expect(
            WindowsSnapGeometry.axRect(fractions: f, screen: main, primaryHeight: h) ==
            WindowsSnapGeometry.axRect(fractions: f, screen: replica, primaryHeight: h)
        )
    }

    @Test func testTargetScreenByNameWins() {
        let picked = WindowsSnapGeometry.targetScreen(
            named: "main",
            screens: [main, left, above],
            ledgeScreenIDs: [main.id]
        )
        #expect(picked == main)
    }

    @Test func testTargetScreenDefaultsToLargestNonLedge() {
        let picked = WindowsSnapGeometry.targetScreen(
            named: nil,
            screens: [main, left, above],
            ledgeScreenIDs: [main.id]
        )
        #expect(picked == left)
    }

    @Test func testTargetScreenFallsBackToLargestWhenOnlyLedgeScreen() {
        let picked = WindowsSnapGeometry.targetScreen(
            named: nil,
            screens: [main],
            ledgeScreenIDs: [main.id]
        )
        #expect(picked == main)
    }

    @Test func testUnknownTargetNameFallsBackToDefault() {
        let picked = WindowsSnapGeometry.targetScreen(
            named: "Missing Display",
            screens: [main, left, above],
            ledgeScreenIDs: [main.id]
        )
        #expect(picked == left)
    }
}
