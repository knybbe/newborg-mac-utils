import CoreGraphics
import XCTest
@testable import NewborgCore

/// Pure rect math behind Snap's window placement (0.1.16: tall windows ended under the Dock).
final class SnapFrameMathTests: XCTestCase {
    /// 1512 × 982 pt laptop: menu bar 25 pt at the top, Dock 70 pt at the bottom (top-left coordinates).
    let visible = CGRect(x: 0, y: 25, width: 1512, height: 887)

    func testZoneInsideVisibleFrameIsUnchanged() {
        let zone = CGRect(x: 756, y: 468, width: 756, height: 444)
        XCTAssertEqual(SnapFrameMath.clamp(zone, to: visible), zone)
    }

    func testRequestNeverReachesUnderTheDock() {
        // Half a point past the Dock (pixel → point rounding on a 1.5x mode).
        let zone = CGRect(x: 0, y: 468, width: 756, height: 445)
        let r = SnapFrameMath.clamp(zone, to: visible)
        XCTAssertEqual(r.maxY, visible.maxY)
        XCTAssertEqual(r.height, 444)
        XCTAssertEqual(r.minX, 0)
    }

    func testTallerThanVisibleFrameIsShortenedToIt() {
        let r = SnapFrameMath.clamp(CGRect(x: 10, y: 0, width: 600, height: 2000), to: visible)
        XCTAssertEqual(r, CGRect(x: 10, y: 25, width: 600, height: 887))
    }

    func testClampOnSecondaryScreenWithNegativeOrigin() {
        let v = CGRect(x: -1080, y: -800, width: 1080, height: 1895) // portrait, above-left of the main screen
        let r = SnapFrameMath.clamp(CGRect(x: -1080, y: 200, width: 1080, height: 1000), to: v)
        XCTAssertEqual(r, CGRect(x: -1080, y: 200, width: 1080, height: 895))
        XCTAssertTrue(v.contains(r))
        // Completely off the usable area: moved in, not collapsed.
        let off = SnapFrameMath.clamp(CGRect(x: 500, y: 2000, width: 300, height: 400), to: v)
        XCTAssertEqual(off, CGRect(x: -300, y: 695, width: 300, height: 400))
    }

    func testEmptyVisibleFrameLeavesTargetAlone() {
        let t = CGRect(x: 1, y: 2, width: 3, height: 4)
        XCTAssertEqual(SnapFrameMath.clamp(t, to: .zero), t)
        XCTAssertNil(SnapFrameMath.keepInsideOrigin(actual: t, target: t, visible: .zero))
    }

    func testWindowThatKeptItsTallSizeIsPulledUpToEndAtTheDock() {
        // Bottom zone 444 pt; the app refuses to go below 600 pt.
        let target = CGRect(x: 0, y: 468, width: 756, height: 444)
        let actual = CGRect(x: 0, y: 468, width: 756, height: 600)
        XCTAssertTrue(SnapFrameMath.overhangs(actual, visible))
        let o = SnapFrameMath.keepInsideOrigin(actual: actual, target: target, visible: visible)
        XCTAssertEqual(o, CGPoint(x: 0, y: 312))
        XCTAssertFalse(SnapFrameMath.overhangs(CGRect(origin: o!, size: actual.size), visible))
    }

    func testWindowThatFitsNeedsNoMove() {
        let target = CGRect(x: 0, y: 25, width: 756, height: 444)
        XCTAssertNil(SnapFrameMath.keepInsideOrigin(actual: target, target: target, visible: visible))
        XCTAssertFalse(SnapFrameMath.overhangs(target, visible))
        // Wider than the zone but still inside the screen: stays at the target's origin.
        let wide = CGRect(x: 0, y: 25, width: 900, height: 444)
        XCTAssertNil(SnapFrameMath.keepInsideOrigin(actual: wide, target: target, visible: visible))
    }

    func testRightColumnWindowWiderThanZoneIsPulledLeft() {
        let target = CGRect(x: 1008, y: 25, width: 504, height: 887)
        let actual = CGRect(x: 1008, y: 25, width: 700, height: 887)
        XCTAssertEqual(SnapFrameMath.keepInsideOrigin(actual: actual, target: target, visible: visible), CGPoint(x: 812, y: 25))
    }

    func testTallerThanTheWholeScreenKeepsItsTopBelowTheMenuBar() {
        let target = CGRect(x: 0, y: 25, width: 756, height: 887)
        let actual = CGRect(x: 0, y: 25, width: 756, height: 1200)
        // Can't fit at all: top stays at the menu bar (never above it).
        XCTAssertNil(SnapFrameMath.keepInsideOrigin(actual: actual, target: target, visible: visible))
    }

    func testDriftOnlyWhenTheTargetWasReachedFirst() {
        let target = CGRect(x: 0, y: 25, width: 756, height: 444)
        let reverted = CGRect(x: 0, y: 25, width: 756, height: 887)
        XCTAssertTrue(SnapFrameMath.drifted(settled: reverted, firstReadBack: target, target: target))
        XCTAssertFalse(SnapFrameMath.drifted(settled: target, firstReadBack: target, target: target))
        // Never reached (minimum size): retrying cannot help.
        XCTAssertFalse(SnapFrameMath.drifted(settled: reverted, firstReadBack: reverted, target: target))
        XCTAssertFalse(SnapFrameMath.drifted(settled: nil, firstReadBack: target, target: target))
        XCTAssertFalse(SnapFrameMath.drifted(settled: reverted, firstReadBack: nil, target: target))
    }

    /// Cocoa (bottom-left) visibleFrame → top-left, as `DisplayInventory.topLeft` does it.
    func testVisibleFrameConversionFromCocoaCoordinates() {
        let primaryHeight: CGFloat = 982
        // Cocoa: Dock 70 pt at the bottom, menu bar 25 pt at the top.
        let cocoaVisible = CGRect(x: 0, y: 70, width: 1512, height: 887)
        let topLeft = CGRect(x: cocoaVisible.minX, y: primaryHeight - cocoaVisible.maxY,
                             width: cocoaVisible.width, height: cocoaVisible.height)
        XCTAssertEqual(topLeft, visible)
        XCTAssertEqual(topLeft.maxY, 912) // where the Dock starts, not the screen bottom (982)
    }

    /// The pixel-exact zone path: a bottom zone on a 1.5 px/pt screen ends exactly at the Dock.
    func testBottomZoneOnScaledScreenEndsAtTheDock() {
        let g = DisplayGeometry(pixelWidth: 3840, pixelHeight: 2160,
                                logicalFrame: CGRect(x: 0, y: 0, width: 2560, height: 1440),
                                usableLogicalFrame: CGRect(x: 0, y: 25, width: 2560, height: 1345))
        let u = g.usablePixelRect
        let bottom = PixelRect(minX: 0, minY: u.minY + u.height / 2, maxX: 1920, maxY: u.maxY)
        let r = SnapFrameMath.clamp(g.globalRect(for: bottom), to: g.usableLogicalFrame)
        XCTAssertEqual(r.maxY, g.usableLogicalFrame.maxY, accuracy: 0.5)
        XCTAssertLessThanOrEqual(r.maxY, g.usableLogicalFrame.maxY)
    }
}
