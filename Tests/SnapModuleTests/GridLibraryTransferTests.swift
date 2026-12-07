import XCTest
import NewborgCore
@testable import SnapModule

/// Inactive-screen listing and one-shot undo on LayoutLibrary / LayoutStore.
@MainActor
final class GridLibraryTransferTests: XCTestCase {
    let usable = PixelRect(x: 0, y: 50, width: 3840, height: 2110)
    var away: DisplayLayoutKey { var k = key4K; k.vendorId = 4268; k.logicalWidth = 2560; k.logicalHeight = 1440; return k }
    var other: DisplayLayoutKey { var k = key4K; k.vendorId = 77; return k }

    private func emptyCatalog() -> DisplayCatalog {
        DisplayCatalog(directory: makeUniqueTempDir("unused-catalog"))
    }

    // MARK: Inactive displays

    func testKeyNotConnectedIsListedWithCatalogName() throws {
        let dir = makeUniqueTempDir("inactive")
        defer { try? FileManager.default.removeItem(at: dir) }
        var lib = LayoutLibrary()
        let home = LayoutTemplate.threeColumns.makeLayout(name: "Home", key: away, usable: usable)
        let desk = LayoutTemplate.twoColumns.makeLayout(name: "Desk", key: key4K, usable: usable)
        lib.upsert(home)
        lib.upsert(desk)
        try lib.assign(home.id, to: away)
        try lib.assign(desk.id, to: key4K)
        var catalog = DisplayCatalog(directory: dir)
        catalog.record([(key: away, name: "DELL U4320Q")])

        let list = lib.inactiveDisplays(connected: [key4K], catalog: catalog)
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list.first?.key, away)
        XCTAssertEqual(list.first?.title, "DELL U4320Q")
        XCTAssertEqual(list.first?.layout.id, home.id)
        XCTAssertEqual(list.first?.pixelSizeLabel, "3840 × 2160 px")
        // The connected key is excluded; with nothing connected both are listed in order.
        XCTAssertEqual(lib.inactiveDisplays(connected: [], catalog: catalog).map(\.key), [away, key4K])
        XCTAssertTrue(lib.inactiveDisplays(connected: [key4K, away], catalog: catalog).isEmpty)
    }

    func testAssignedLayoutWinsOverFirstSaved() throws {
        var lib = LayoutLibrary()
        let first = LayoutTemplate.full.makeLayout(name: "First", key: away, usable: usable)
        let second = LayoutTemplate.twoRows.makeLayout(name: "Second", key: away, usable: usable)
        lib.upsert(first)
        lib.upsert(second)
        try lib.assign(second.id, to: away)
        let list = lib.inactiveDisplays(connected: [key4K], catalog: emptyCatalog())
        XCTAssertEqual(list.map(\.layout.id), [second.id])
    }

    func testWithoutAssignmentFirstSavedIsUsedAndTitleFallsBack() {
        var lib = LayoutLibrary()
        let first = LayoutTemplate.full.makeLayout(name: "First", key: away, usable: usable)
        let second = LayoutTemplate.twoRows.makeLayout(name: "Second", key: away, usable: usable)
        lib.upsert(first)
        lib.upsert(second)
        let list = lib.inactiveDisplays(connected: [key4K], catalog: emptyCatalog())
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list.first?.layout.id, first.id)
        XCTAssertNil(list.first?.name)
        XCTAssertEqual(list.first?.title, "Saved screen")
    }

    // MARK: Undo

    private func plan(onto key: DisplayLayoutKey, in lib: LayoutLibrary, name: String = "Pasted") throws -> GridImportPlan {
        let src = LayoutTemplate.threeColumns.makeLayout(name: name, key: away, usable: usable)
        return try GridImportPlan.make(layout: src, sourceName: "DELL U4320Q", targetKey: key, targetName: "Target",
                                       targetUsable: usable, current: lib.activeLayout(for: key))
    }

    func testApplyAndUndoWhenPreviouslyNone() throws {
        var lib = LayoutLibrary()
        let before = lib
        let p = try plan(onto: other, in: lib)
        let undo = try lib.apply(p)
        XCTAssertNil(undo.previousLayoutId)
        XCTAssertEqual(lib.activeLayout(for: other)?.id, p.layout.id)
        lib.undo(undo)
        XCTAssertNil(lib.activeLayout(for: other))
        XCTAssertEqual(lib, before)
    }

    func testApplyAndUndoRestoresPreviousLayout() throws {
        var lib = LayoutLibrary()
        let old = LayoutTemplate.twoColumns.makeLayout(name: "Old", key: other, usable: usable)
        lib.upsert(old)
        try lib.assign(old.id, to: other)
        let p = try plan(onto: other, in: lib)
        XCTAssertEqual(p.replaces?.id, old.id)
        let undo = try lib.apply(p)
        XCTAssertEqual(undo.previousLayoutId, old.id)
        XCTAssertEqual(lib.activeLayout(for: other)?.id, p.layout.id)
        XCTAssertEqual(lib.layouts(for: other).count, 2)
        lib.undo(undo)
        XCTAssertEqual(lib.activeLayout(for: other)?.id, old.id)
        XCTAssertEqual(lib.layouts(for: other).map(\.id), [old.id])
    }

    func testStoreApplyAndUndoPersist() throws {
        let dir = makeUniqueTempDir("store")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LayoutStore(directory: dir)
        XCTAssertEqual(store.directory, dir)
        let p = try plan(onto: other, in: store.library)
        let undo = try store.applyGridPlan(p)
        XCTAssertEqual(LayoutStore(directory: dir).library.activeLayout(for: other)?.id, p.layout.id)
        try store.undoGridChange(undo)
        let reloaded = LayoutStore(directory: dir)
        XCTAssertNil(reloaded.library.activeLayout(for: other))
        XCTAssertTrue(reloaded.library.document.layouts.isEmpty)
    }
}
