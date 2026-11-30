import CoreGraphics
import Testing
@testable import BobNativeCore

@Suite("Wisp layout (FA-3)")
struct WispLayoutTests {
    private let size = CGSize(width: 52, height: 52)
    private let main = DisplayFrame(id: "main", frame: CGRect(x: 0, y: 0, width: 1440, height: 875))
    private let side = DisplayFrame(id: "side", frame: CGRect(x: 1440, y: -200, width: 1920, height: 1055))

    @Test func clampKeepsTheWholeGhostInsideTheFrame() {
        let p = WispLayout.clamp(origin: CGPoint(x: 5000, y: -50), size: size, in: main.frame)
        #expect(p == CGPoint(x: 1440 - 52, y: 0))
        let q = WispLayout.clamp(origin: CGPoint(x: -30, y: 9000), size: size, in: main.frame)
        #expect(q == CGPoint(x: 0, y: 875 - 52))
    }

    @Test func snapRestsAgainstTheNearerSideWithAMargin() {
        let left = WispLayout.snap(origin: CGPoint(x: 300, y: 400), size: size, in: main.frame)
        #expect(left == CGPoint(x: WispLayout.margin, y: 400))
        let right = WispLayout.snap(origin: CGPoint(x: 900, y: 400), size: size, in: main.frame)
        #expect(right == CGPoint(x: 1440 - 52 - WispLayout.margin, y: 400))
    }

    @Test func snapKeepsAMarginAtTheTopAndBottom() {
        let low = WispLayout.snap(origin: CGPoint(x: 10, y: -40), size: size, in: main.frame)
        #expect(low.y == WispLayout.margin)
        let high = WispLayout.snap(origin: CGPoint(x: 10, y: 5000), size: size, in: main.frame)
        #expect(high.y == 875 - 52 - WispLayout.margin)
    }

    @Test func aGhostBelongsToTheDisplayHoldingMostOfIt() {
        let ghost = CGRect(x: 1430, y: 100, width: 52, height: 52) // 10 pt on main, 42 on the side display
        #expect(WispLayout.display(for: ghost, in: [main, side])?.id == "side")
        let lost = CGRect(x: 9000, y: 9000, width: 52, height: 52)
        #expect(WispLayout.display(for: lost, in: [main, side])?.id == "side")
        #expect(WispLayout.display(for: ghost, in: []) == nil)
    }

    @Test func theDefaultPlaceIsTheBottomRightOfTheMainDisplay() {
        let placed = WispLayout.defaultPlacement(displays: [main, side])
        #expect(placed?.display == "main")
        #expect(placed?.origin == CGPoint(x: 1440 - 52 - WispLayout.margin, y: WispLayout.defaultLift))
        #expect(WispLayout.defaultPlacement(displays: []) == nil)
    }

    @Test func savedPositionsAreRelativeToTheirDisplay() {
        let saved = [WispPosition(display: "side", x: 100, y: 300)]
        let placed = WispLayout.restore(saved: saved, displays: [main, side])
        #expect(placed?.display == "side")
        #expect(placed?.origin == CGPoint(x: 1540, y: 100))
        // The display moved in the arrangement: the ghost moves with it.
        let moved = DisplayFrame(id: "side", frame: CGRect(x: -1920, y: 0, width: 1920, height: 1055))
        #expect(WispLayout.restore(saved: saved, displays: [main, moved])?.origin == CGPoint(x: -1820, y: 300))
    }

    @Test func aMissingDisplayFallsBackToTheDefaultAndAnOldSizeIsClamped() {
        let saved = [WispPosition(display: "gone", x: 100, y: 300)]
        let placed = WispLayout.restore(saved: saved, displays: [main])
        #expect(placed?.display == "main")
        #expect(placed?.origin == WispLayout.defaultPlacement(displays: [main])?.origin)
        // The display got smaller since the position was saved.
        let small = DisplayFrame(id: "main", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let clamped = WispLayout.restore(saved: [WispPosition(display: "main", x: 5000, y: 5000)], displays: [small])
        #expect(clamped?.origin == CGPoint(x: 800 - 52, y: 600 - 52))
        // Garbage is skipped.
        let junk = [WispPosition(display: "main", x: .nan, y: 1)]
        #expect(WispLayout.restore(saved: junk, displays: [main])?.origin == WispLayout.defaultPlacement(displays: [main])?.origin)
    }

    @Test func theRelativePositionRoundTrips() {
        let origin = CGPoint(x: 1600, y: 50)
        let rel = WispLayout.relativePosition(origin: origin, display: side)
        #expect(rel == WispPosition(display: "side", x: 160, y: 250))
        #expect(WispLayout.restore(saved: [rel], displays: [main, side])?.origin == origin)
    }

    @Test func thePanelOpensTowardTheMiddleAndStaysOnScreen() {
        let panel = CGSize(width: 320, height: 420)
        // Ghost at the bottom right: the panel opens up and to the left.
        let ghostBR = CGRect(x: 1440 - 62, y: 140, width: 52, height: 52)
        let a = WispLayout.panelOrigin(ghost: ghostBR, panelSize: panel, in: main.frame)
        #expect(a.x == ghostBR.maxX - 320)
        #expect(a.y == ghostBR.maxY + WispLayout.panelGap)
        // Ghost at the top left: the panel opens down and to the right.
        let ghostTL = CGRect(x: 10, y: 800, width: 52, height: 52)
        let b = WispLayout.panelOrigin(ghost: ghostTL, panelSize: panel, in: main.frame)
        #expect(b.x == 10)
        #expect(b.y == ghostTL.minY - WispLayout.panelGap - 420)
        // A small display: still inside.
        let tiny = CGRect(x: 0, y: 0, width: 300, height: 300)
        let c = WispLayout.panelOrigin(ghost: CGRect(x: 240, y: 20, width: 52, height: 52), panelSize: panel, in: tiny)
        #expect(c == CGPoint(x: 0, y: 0))
    }
}
