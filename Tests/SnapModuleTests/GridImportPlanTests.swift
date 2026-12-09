import XCTest
import NewborgCore
@testable import SnapModule

@MainActor
final class GridImportPlanTests: XCTestCase {
    /// Mac side of a 4K screen: menu bar at the top (usable y = 50, h = 2110).
    let macKey = DisplayLayoutKey(vendorId: 19501, productId: 29459, pixelWidth: 3840, pixelHeight: 2160,
                                  logicalWidth: 1920, logicalHeight: 1080, rotationDegrees: 0)
    let macUsable = PixelRect(x: 0, y: 50, width: 3840, height: 2110)
    /// Windows side: taskbar at the bottom (usable y = 0, h = 2112).
    let winKey = DisplayLayoutKey(vendorId: 4268, productId: 41120, pixelWidth: 3840, pixelHeight: 2160,
                                  logicalWidth: 2560, logicalHeight: 1440, rotationDegrees: 0)
    let winUsable = PixelRect(x: 0, y: 0, width: 3840, height: 2112)

    private func golden(_ name: String) throws -> SnapGridTransfer {
        try SnapGridTransfer.decode(try snapGridFixtureText(name))
    }

    private func assertNoOverlaps(_ zones: [Zone], file: StaticString = #filePath, line: UInt = #line) {
        for i in zones.indices {
            for j in zones.indices where j > i {
                XCTAssertFalse(zones[i].rect.intersects(zones[j].rect), "\(zones[i].id) overlaps \(zones[j].id)", file: file, line: line)
            }
        }
    }

    func testWindowsGridOntoMacScalesEdges() throws {
        let current = LayoutTemplate.full.makeLayout(name: "Old", key: macKey, usable: macUsable)
        let plan = try GridImportPlan.make(grid: try golden(goldenWindows), targetKey: macKey, targetName: "LG HDR 4K",
                                           targetUsable: macUsable, current: current)
        XCTAssertTrue(plan.adjusted)
        XCTAssertEqual(plan.replaces?.id, current.id)
        XCTAssertEqual(plan.sourceName, "DELL U4320Q")
        XCTAssertEqual(plan.sourcePlatform, "Windows")
        XCTAssertEqual(plan.targetName, "LG HDR 4K")
        XCTAssertEqual(plan.layout.name, "Home")
        XCTAssertEqual(plan.layout.displayKey, macKey)
        XCTAssertEqual(plan.layout.usableRect, macUsable)
        XCTAssertEqual(plan.layout.zones, [
            Zone(id: "zone-1", rect: PixelRect(x: 0, y: 50, width: 1280, height: 2110)),
            Zone(id: "zone-2", rect: PixelRect(x: 1280, y: 50, width: 1280, height: 2110)),
            Zone(id: "zone-3", rect: PixelRect(x: 2560, y: 50, width: 1280, height: 2110)),
        ])
        XCTAssertNoThrow(try plan.layout.validate(minZoneSize: 1))
        assertNoOverlaps(plan.layout.zones)
    }

    func testMacGridOntoWindowsScalesEdges() throws {
        let plan = try GridImportPlan.make(grid: try golden(goldenMac), targetKey: winKey, targetName: "DELL U4320Q",
                                           targetUsable: winUsable, current: nil)
        XCTAssertTrue(plan.adjusted)
        XCTAssertNil(plan.replaces)
        XCTAssertEqual(plan.layout.usableRect, winUsable)
        XCTAssertEqual(plan.layout.zones, [
            Zone(id: "zone-1", rect: PixelRect(x: 0, y: 0, width: 3840, height: 1056)),
            Zone(id: "zone-2", rect: PixelRect(x: 0, y: 1056, width: 3840, height: 1056)),
        ])
        // The shared edge stays shared.
        XCTAssertEqual(plan.layout.zones[0].rect.maxY, plan.layout.zones[1].rect.minY)
        XCTAssertNoThrow(try plan.layout.validate(minZoneSize: 1))
    }

    func testExactCopyWhenUsableAreaIsTheSame() throws {
        let grid = try golden(goldenMac)
        let plan = try GridImportPlan.make(grid: grid, targetKey: winKey, targetName: "T", targetUsable: macUsable, current: nil)
        XCTAssertFalse(plan.adjusted)
        XCTAssertEqual(plan.layout.zones, grid.layout.zones)
        XCTAssertEqual(plan.layout.usableRect, macUsable)
    }

    /// Zones that don't touch a side that moved keep their exact pixels.
    func testExactCopyWhenNoZoneTouchesAMovedSide() throws {
        let src = ZoneLayout(name: "Centre", displayKey: macKey, usableRect: macUsable, zones: [
            Zone(id: "a", rect: PixelRect(x: 400, y: 300, width: 1500, height: 1200)),
            Zone(id: "b", rect: PixelRect(x: 1900, y: 300, width: 1500, height: 1200)),
        ])
        let target = PixelRect(x: 0, y: 0, width: 3840, height: 2112)
        let plan = try GridImportPlan.make(layout: src, sourceName: "S", targetKey: winKey, targetName: "T",
                                           targetUsable: target, current: nil)
        XCTAssertFalse(plan.adjusted)
        XCTAssertEqual(plan.layout.zones, src.zones)
    }

    /// 0.1.16 bug fix: a grid that fills its usable area used to be copied unchanged into a larger
    /// usable area, leaving a strip with no zone (and windows from the source screen overlapping
    /// differently sized zones). It now grows to the new sides: no gap, no overlap.
    func testGridFillingItsAreaGrowsIntoALargerUsableArea() throws {
        let grid = try golden(goldenMac)
        let target = PixelRect(x: 0, y: 25, width: 3840, height: 2135)
        let plan = try GridImportPlan.make(grid: grid, targetKey: winKey, targetName: "T", targetUsable: target, current: nil)
        XCTAssertTrue(plan.adjusted)
        // 1055 · 2135 / 2110 = 1067.5 → 1068.
        XCTAssertEqual(plan.layout.zones, [
            Zone(id: "zone-1", rect: PixelRect(x: 0, y: 25, width: 3840, height: 1068)),
            Zone(id: "zone-2", rect: PixelRect(x: 0, y: 1093, width: 3840, height: 1067)),
        ])
        CopyGeometryChecks.assertTiles(plan.layout.zones, target)
    }

    func testWindowsGridOntoScreenWithoutTaskbarFillsToTheBottom() throws {
        let grid = try golden(goldenWindows)
        let full = PixelRect(x: 0, y: 0, width: 3840, height: 2160)
        let plan = try GridImportPlan.make(grid: grid, targetKey: winKey, targetName: "T", targetUsable: full, current: nil)
        XCTAssertTrue(plan.adjusted)
        XCTAssertEqual(plan.layout.zones.map(\.rect.maxY), [2160, 2160, 2160])
        XCTAssertEqual(plan.layout.zones.map(\.rect.minX), [0, 1280, 2560])
        CopyGeometryChecks.assertTiles(plan.layout.zones, full)
    }

    func testPlanAlwaysGetsAFreshId() throws {
        let grid = try golden(goldenMac)
        let a = try GridImportPlan.make(grid: grid, targetKey: macKey, targetName: "T", targetUsable: macUsable, current: nil)
        let b = try GridImportPlan.make(grid: grid, targetKey: macKey, targetName: "T", targetUsable: macUsable, current: nil)
        XCTAssertNotEqual(a.layout.id, b.layout.id)
        XCTAssertFalse(a.adjusted)
    }

    func testRoundingKeepsSharedEdgesWithoutOverlap() throws {
        let target = PixelRect(x: 0, y: 0, width: 3800, height: 2112) // e.g. Dock on the right
        let plan = try GridImportPlan.make(grid: try golden(goldenWindows), targetKey: winKey, targetName: "T",
                                           targetUsable: target, current: nil)
        XCTAssertTrue(plan.adjusted)
        // 1280·3800/3840 = 1266.67 → 1267; 2560·3800/3840 = 2533.33 → 2533.
        XCTAssertEqual(plan.layout.zones.map(\.rect.minX), [0, 1267, 2533])
        XCTAssertEqual(plan.layout.zones.map(\.rect.maxX), [1267, 2533, 3800])
        assertNoOverlaps(plan.layout.zones)
        XCTAssertNoThrow(try plan.layout.validate(minZoneSize: 1))
    }

    func testScalingWithOffsetSourceAndTarget() throws {
        // Source starts at y = 50; target starts at y = 100 and is shorter.
        let src = ZoneLayout(name: "Rows", displayKey: macKey, usableRect: macUsable, zones: [
            Zone(id: "top", rect: PixelRect(x: 0, y: 50, width: 3840, height: 1000)),
            Zone(id: "bottom", rect: PixelRect(x: 0, y: 1050, width: 3840, height: 1110)),
        ])
        let target = PixelRect(x: 0, y: 100, width: 3840, height: 2000)
        let plan = try GridImportPlan.make(layout: src, sourceName: "S", targetKey: winKey, targetName: "T",
                                           targetUsable: target, current: nil)
        // 1000·2000/2110 = 947.87 → 948.
        XCTAssertEqual(plan.layout.zones[0].rect, PixelRect(x: 0, y: 100, width: 3840, height: 948))
        XCTAssertEqual(plan.layout.zones[1].rect, PixelRect(x: 0, y: 1048, width: 3840, height: 1052))
    }

    func testRoundHalfUp() {
        XCTAssertEqual(GridImportPlan.roundHalfUp(1, 2), 1)   // 0.5 → 1
        XCTAssertEqual(GridImportPlan.roundHalfUp(3, 2), 2)   // 1.5 → 2
        XCTAssertEqual(GridImportPlan.roundHalfUp(5, 4), 1)   // 1.25 → 1
        XCTAssertEqual(GridImportPlan.roundHalfUp(7, 4), 2)   // 1.75 → 2
        XCTAssertEqual(GridImportPlan.roundHalfUp(0, 7), 0)
        XCTAssertEqual(GridImportPlan.roundHalfUp(-1, 2), 0)  // −0.5 → 0 (half up)
        XCTAssertEqual(GridImportPlan.roundHalfUp(-3, 2), -1) // −1.5 → −1
        XCTAssertEqual(GridImportPlan.roundHalfUp(32768 * 32768, 32768), 32768)
    }

    func testPixelMismatchIsRefusedWithSpecSentence() throws {
        let lg = DisplayLayoutKey(vendorId: 1, productId: 2, pixelWidth: 2560, pixelHeight: 1440,
                                  logicalWidth: 2560, logicalHeight: 1440, rotationDegrees: 0)
        XCTAssertThrowsError(try GridImportPlan.make(grid: try golden(goldenWindows), targetKey: lg, targetName: "LG HDR 4K",
                                                     targetUsable: PixelRect(x: 0, y: 0, width: 2560, height: 1440), current: nil)) {
            XCTAssertEqual($0 as? SnapGridError, .pixelSizeMismatch(
                "This grid is for a 3840 × 2160 px screen, but “LG HDR 4K” is 2560 × 1440 px. A grid can only be copied to a screen with the same pixel size."))
            XCTAssertEqual(($0 as? LocalizedError)?.errorDescription,
                           "This grid is for a 3840 × 2160 px screen, but “LG HDR 4K” is 2560 × 1440 px. A grid can only be copied to a screen with the same pixel size.")
        }
    }

    func testDifferentLogicalSizeAndRotationLabelAreAllowed() throws {
        var odd = macKey
        odd.logicalWidth = 3008; odd.logicalHeight = 1692; odd.rotationDegrees = 180
        XCTAssertNoThrow(try GridImportPlan.make(grid: try golden(goldenMac), targetKey: odd, targetName: "T",
                                                 targetUsable: macUsable, current: nil))
    }

    func testZoneThatWouldVanishIsTooSmall() {
        let src = ZoneLayout(name: "Slim", displayKey: winKey, usableRect: winUsable, zones: [
            Zone(id: "sliver", rect: PixelRect(x: 0, y: 0, width: 1, height: 2112)),
            Zone(id: "rest", rect: PixelRect(x: 1, y: 0, width: 3839, height: 2112)),
        ])
        let target = PixelRect(x: 0, y: 0, width: 1000, height: 2112)
        XCTAssertThrowsError(try GridImportPlan.make(layout: src, sourceName: "S", targetKey: winKey, targetName: "T",
                                                     targetUsable: target, current: nil)) {
            XCTAssertEqual($0 as? SnapGridError, .tooSmall)
        }
    }
}
