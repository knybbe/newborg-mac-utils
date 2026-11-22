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

    func testCopyToIncompatibleScreenIsRejectedWithoutChanges() throws {
        var (lib, l) = try makeLibrary()
        let before = lib
        XCTAssertThrowsError(try lib.copy(l.id, to: scaled)) {
            guard case LayoutLibraryError.incompatibleDisplay = $0 else { return XCTFail() }
        }
        XCTAssertEqual(lib, before)
    }

    func testCopyRejectsWhenZonesWouldSitUnderMenuBar() throws {
        var (lib, l) = try makeLibrary()
        XCTAssertThrowsError(try lib.copy(l.id, to: otherVendor, usableRect: PixelRect(x: 0, y: 80, width: 3840, height: 2080)))
    }

    func testCopyTargetsOnlyCompatible() throws {
        let (lib, l) = try makeLibrary()
        XCTAssertEqual(lib.copyTargets(for: l, among: [key4K, otherVendor, scaled]), [otherVendor])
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
