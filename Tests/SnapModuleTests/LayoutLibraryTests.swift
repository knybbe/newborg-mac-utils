import XCTest
import NewborgCore
@testable import SnapModule

@MainActor
final class LayoutLibraryTests: XCTestCase {
    let usable = PixelRect(x: 0, y: 50, width: 3840, height: 2110)
    var otherVendor: DisplayLayoutKey { var k = key4K; k.vendorId = 99; return k }
    var scaled: DisplayLayoutKey { var k = key4K; k.logicalWidth = 1920; k.logicalHeight = 1080; return k }

    func makeLibrary() throws -> (LayoutLibrary, ZoneLayout) {
        var lib = LayoutLibrary()
        let l = LayoutTemplate.twoColumns.makeLayout(name: "Two", key: key4K, usable: usable)
        lib.upsert(l)
        try lib.assign(l.id, to: key4K)
        return (lib, l)
    }

    func testActiveLayout() throws {
        let (lib, l) = try makeLibrary()
        XCTAssertEqual(lib.activeLayout(for: key4K)?.id, l.id)
        XCTAssertNil(lib.activeLayout(for: otherVendor))
    }

    func testCopyClonesExactRects() throws {
        var (lib, l) = try makeLibrary()
        let c = try lib.copy(l.id, to: otherVendor)
        XCTAssertNotEqual(c.id, l.id)
        XCTAssertEqual(c.zones, l.zones)
        XCTAssertEqual(lib.activeLayout(for: otherVendor)?.id, c.id)
    }

    var smaller: DisplayLayoutKey {
        DisplayLayoutKey(vendorId: 7, productId: 8, pixelWidth: 2560, pixelHeight: 1440,
                         logicalWidth: 2560, logicalHeight: 1440, rotationDegrees: 0)
    }
    var rotated180: DisplayLayoutKey { var k = key4K; k.rotationDegrees = 180; return k }

    func testCopyToDifferentPixelSizeIsRejectedWithoutChanges() throws {
        var (lib, l) = try makeLibrary()
        let before = lib
        XCTAssertThrowsError(try lib.copy(l.id, to: smaller)) {
            guard case SnapGridError.pixelSizeMismatch(let sentence) = $0 else { return XCTFail("\($0)") }
            XCTAssertTrue(sentence.hasPrefix("This grid is for a 3840 × 2160 px screen, but"), sentence)
            XCTAssertTrue(sentence.hasSuffix("is 2560 × 1440 px. A grid can only be copied to a screen with the same pixel size."), sentence)
        }
        XCTAssertEqual(lib, before)
    }

    func testCopyToDifferentScalingOrRotationLabelIsAllowed() throws {
        var (lib, l) = try makeLibrary()
        let a = try lib.copy(l.id, to: scaled)
        let b = try lib.copy(l.id, to: rotated180)
        XCTAssertEqual(a.zones, l.zones)
        XCTAssertEqual(b.zones, l.zones)
        XCTAssertEqual(lib.activeLayout(for: scaled)?.id, a.id)
    }

    /// The menu-bar/Dock guard now scales the grid to the usable area instead of refusing.
    func testCopyScalesWhenZonesWouldSitUnderMenuBar() throws {
        var (lib, l) = try makeLibrary()
        let u = PixelRect(x: 0, y: 80, width: 3840, height: 2080)
        let c = try lib.copy(l.id, to: otherVendor, usableRect: u)
        XCTAssertEqual(c.usableRect, u)
        XCTAssertTrue(c.fits(in: u))
        XCTAssertNoThrow(try c.validate())
        XCTAssertEqual(c.zones.map(\.id), l.zones.map(\.id))
        XCTAssertEqual(c.zones[0].rect.maxX, c.zones[1].rect.minX)
        XCTAssertEqual(lib.activeLayout(for: otherVendor)?.id, c.id)
    }

    func testCopyPlanIsExactWhenUsableAreaMatches() throws {
        let (lib, l) = try makeLibrary()
        let plan = try lib.copyPlan(l.id, to: scaled, targetName: "B", usableRect: usable)
        XCTAssertFalse(plan.adjusted)
        XCTAssertEqual(plan.layout.zones, l.zones)
        XCTAssertNil(plan.replaces)
    }

    /// Copy to a screen whose menu bar is shorter: the columns grow to its top instead of leaving a gap.
    func testCopyPlanGrowsToALargerUsableArea() throws {
        let (lib, l) = try makeLibrary()
        let u = PixelRect(x: 0, y: 25, width: 3840, height: 2135)
        let plan = try lib.copyPlan(l.id, to: scaled, targetName: "B", usableRect: u)
        XCTAssertTrue(plan.adjusted)
        XCTAssertEqual(plan.layout.zones.map(\.rect.minY), [25, 25])
        XCTAssertEqual(plan.layout.zones.map(\.rect.maxY), [2160, 2160])
        XCTAssertEqual(plan.layout.zones.map(\.rect.minX), l.zones.map(\.rect.minX))
        CopyGeometryChecks.assertTiles(plan.layout.zones, u)
    }

    func testCopyTargetsOnlyCompatible() throws {
        let (lib, l) = try makeLibrary()
        XCTAssertEqual(lib.copyTargets(for: l, among: [key4K, otherVendor, scaled, smaller, rotated180]),
                       [otherVendor, scaled, rotated180])
    }

    func testExportImportDuplicate() throws {
        var (lib, l) = try makeLibrary()
        let doc = try LayoutDocument.decode(lib.exportDocument(layoutIds: [l.id]).encode())
        try lib.importDocument(doc, onConflict: .duplicate)
        XCTAssertEqual(lib.layouts(for: key4K).count, 2)
        try lib.importDocument(doc, onConflict: .replace)
        XCTAssertEqual(lib.layouts(for: key4K).count, 2)
    }
}
