import XCTest
import NewborgCore
@testable import SnapModule

@MainActor
final class ZoneSelectionTests: XCTestCase {
    // 2 x 2 grid of 200 x 100 zones on a 400 x 200 canvas.
    let grid = [
        Zone(id: "a", rect: PixelRect(x: 0, y: 0, width: 200, height: 100)),
        Zone(id: "b", rect: PixelRect(x: 200, y: 0, width: 200, height: 100)),
        Zone(id: "c", rect: PixelRect(x: 0, y: 100, width: 200, height: 100)),
        Zone(id: "d", rect: PixelRect(x: 200, y: 100, width: 200, height: 100)),
    ]

    func testInteriorPicksOneZone() {
        var s = ZoneSelector(band: 12, hysteresis: 3)
        XCTAssertEqual(s.select(at: PixelPoint(x: 50, y: 50), in: grid),
                       ZoneSelection(zoneIds: ["a"], rect: grid[0].rect))
    }

    func testBoundaryPicksBoth() {
        var s = ZoneSelector(band: 12, hysteresis: 3)
        XCTAssertEqual(s.select(at: PixelPoint(x: 195, y: 50), in: grid),
                       ZoneSelection(zoneIds: ["a", "b"], rect: PixelRect(x: 0, y: 0, width: 400, height: 100)))
    }

    func testJunctionPicksAllFour() {
        var s = ZoneSelector(band: 12, hysteresis: 3)
        XCTAssertEqual(s.select(at: PixelPoint(x: 201, y: 99), in: grid)?.zoneIds, ["a", "b", "c", "d"])
    }

    func testLShapeReducesToHoveredZone() {
        let l = Array(grid.prefix(3)) // d missing -> a+b+c is an L
        var s = ZoneSelector(band: 12, hysteresis: 3)
        let sel = s.select(at: PixelPoint(x: 205, y: 95), in: l)
        XCTAssertEqual(sel, ZoneSelection(zoneIds: ["b"], rect: grid[1].rect))
    }

    func testGapPicksNearestZone() {
        let gapped = [Zone(id: "left", rect: PixelRect(x: 0, y: 0, width: 100, height: 100)),
                      Zone(id: "right", rect: PixelRect(x: 300, y: 0, width: 100, height: 100))]
        var s = ZoneSelector(band: 12, hysteresis: 3)
        XCTAssertEqual(s.select(at: PixelPoint(x: 250, y: 50), in: gapped)?.zoneIds, ["right"])
    }

    func testDisconnectedCandidatesDoNotBridgeGaps() {
        let gapped = [Zone(id: "left", rect: PixelRect(x: 0, y: 0, width: 100, height: 100)),
                      Zone(id: "right", rect: PixelRect(x: 110, y: 0, width: 100, height: 100))]
        var s = ZoneSelector(band: 12, hysteresis: 3)
        XCTAssertEqual(s.select(at: PixelPoint(x: 104, y: 50), in: gapped)?.zoneIds, ["left"])
    }

    func testHysteresisKeepsSelectionNearBand() {
        var s = ZoneSelector(band: 12, hysteresis: 3)
        XCTAssertEqual(s.select(at: PixelPoint(x: 195, y: 50), in: grid)?.zoneIds, ["a", "b"])
        XCTAssertEqual(s.select(at: PixelPoint(x: 186, y: 50), in: grid)?.zoneIds, ["a", "b"])
        XCTAssertEqual(s.select(at: PixelPoint(x: 184, y: 50), in: grid)?.zoneIds, ["a"])
        // Without history the same point picks one zone.
        var fresh = ZoneSelector(band: 12, hysteresis: 3)
        XCTAssertEqual(fresh.select(at: PixelPoint(x: 186, y: 50), in: grid)?.zoneIds, ["a"])
    }

    func testRectangularUnion() {
        XCTAssertEqual(ZoneSelector.rectangularUnion(grid), PixelRect(x: 0, y: 0, width: 400, height: 200))
        XCTAssertNil(ZoneSelector.rectangularUnion([grid[0], grid[3]]))
    }

    func testEmptyLayoutSelectsNothing() {
        var s = ZoneSelector(band: 12, hysteresis: 3)
        XCTAssertNil(s.select(at: PixelPoint(x: 1, y: 1), in: []))
    }
}
