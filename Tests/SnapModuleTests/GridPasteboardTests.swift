import AppKit
import XCTest
import NewborgCore
@testable import SnapModule

/// SnapModule's Copy Grid / Paste Grid / Copy to / Undo flows on a temp store and a fake clipboard.
@MainActor
final class GridPasteboardTests: XCTestCase {
    let awayKey = DisplayLayoutKey(vendorId: 4268, productId: 41120, pixelWidth: 3840, pixelHeight: 2160,
                                   logicalWidth: 2560, logicalHeight: 1440, rotationDegrees: 0)
    let usable = PixelRect(x: 0, y: 0, width: 3840, height: 2112)

    /// A 4K screen that looks like 1920 × 1080 with a 25 pt menu bar → usable px (0, 50, 3840, 2110).
    func fakeDisplay(name: String = "LG HDR 4K", pixels: (Int, Int) = (3840, 2160), vendor: UInt32 = 19501) -> DisplayInfo {
        let key = DisplayLayoutKey(vendorId: vendor, productId: 29459, pixelWidth: pixels.0, pixelHeight: pixels.1,
                                   logicalWidth: pixels.0 / 2, logicalHeight: pixels.1 / 2, rotationDegrees: 0)
        let logical = CGRect(x: 0, y: 0, width: CGFloat(pixels.0 / 2), height: CGFloat(pixels.1 / 2))
        let geo = DisplayGeometry(pixelWidth: pixels.0, pixelHeight: pixels.1, logicalFrame: logical,
                                  usableLogicalFrame: CGRect(x: 0, y: 25, width: logical.width, height: logical.height - 25))
        return DisplayInfo(displayId: 9001, name: name, isBuiltin: false, key: key, geometry: geo)
    }

    /// A module on `dir` with one saved grid ("Home") under a key that is never connected.
    func makeModule(_ dir: URL, pasteboard: InMemoryGridPasteboard) throws -> (SnapModule, ZoneLayout) {
        let store = LayoutStore(directory: dir)
        let home = LayoutTemplate.threeColumns.makeLayout(name: "Home", key: awayKey, usable: usable)
        try store.update { lib in
            lib.upsert(home)
            try lib.assign(home.id, to: awayKey)
        }
        var catalog = DisplayCatalog(directory: dir)
        catalog.record([(key: awayKey, name: "DELL U4320Q")])
        let module = SnapModule(settings: SettingsStore(directory: dir), store: store,
                                pasteboard: pasteboard, recordDisplayNames: false)
        return (module, home)
    }

    func testCopyInactiveGridToClipboard() throws {
        let dir = makeUniqueTempDir("module")
        defer { try? FileManager.default.removeItem(at: dir) }
        let pb = InMemoryGridPasteboard()
        let (snap, home) = try makeModule(dir, pasteboard: pb)
        let inactive = try XCTUnwrap(snap.inactiveDisplays.first { $0.key == awayKey })
        XCTAssertEqual(inactive.title, "DELL U4320Q")

        let m = snap.copyGridToClipboard(inactive: inactive)
        XCTAssertFalse(m.isError)
        XCTAssertEqual(m.text, "Copied “Home” (3840 × 2160 px) to the clipboard.")
        let grid = try SnapGridTransfer.decode(try XCTUnwrap(pb.text))
        XCTAssertEqual(grid.displayName, "DELL U4320Q")
        XCTAssertEqual(grid.platform, "macOS")
        XCTAssertEqual(grid.layout.zones, home.zones)
        XCTAssertEqual(grid.display.logicalWidth, 2560)
    }

    func testCopyGridWithoutSavedLayout() throws {
        let dir = makeUniqueTempDir("module")
        defer { try? FileManager.default.removeItem(at: dir) }
        let pb = InMemoryGridPasteboard()
        let (snap, _) = try makeModule(dir, pasteboard: pb)
        let m = snap.copyGridToClipboard(from: fakeDisplay())
        XCTAssertTrue(m.isError)
        XCTAssertEqual(m.text, "This screen has no saved grid yet.")
        XCTAssertEqual(pb.writes, 0)
    }

    func testPasteConfirmApplyAndUndo() throws {
        let dir = makeUniqueTempDir("module")
        defer { try? FileManager.default.removeItem(at: dir) }
        let pb = InMemoryGridPasteboard(text: try snapGridFixtureText(goldenWindows))
        let (snap, _) = try makeModule(dir, pasteboard: pb)
        let target = fakeDisplay()
        XCTAssertEqual(target.geometry.usablePixelRect, PixelRect(x: 0, y: 50, width: 3840, height: 2110))

        let plan = try snap.pasteGridPlan(onto: target)
        XCTAssertTrue(plan.adjusted)
        XCTAssertNil(plan.replaces)
        XCTAssertEqual(plan.sourceName, "DELL U4320Q")
        XCTAssertNil(snap.store.library.activeLayout(for: target.key), "planning must not save anything")

        let m = snap.applyGridPlan(plan)
        XCTAssertFalse(m.isError)
        XCTAssertTrue(m.offersUndo)
        XCTAssertEqual(snap.store.library.activeLayout(for: target.key)?.id, plan.layout.id)
        XCTAssertEqual(snap.pendingUndo?.addedLayoutId, plan.layout.id)
        XCTAssertNil(snap.pendingUndo?.previousLayoutId)

        let u = snap.undoLastGridChange()
        XCTAssertFalse(u.isError)
        XCTAssertNil(snap.pendingUndo)
        XCTAssertNil(snap.store.library.activeLayout(for: target.key))
        XCTAssertFalse(snap.store.library.document.layouts.contains { $0.id == plan.layout.id })
        // One-shot.
        XCTAssertEqual(snap.undoLastGridChange().text, "Nothing to undo.")
    }

    func testNewerApplyReplacesUndoPayload() throws {
        let dir = makeUniqueTempDir("module")
        defer { try? FileManager.default.removeItem(at: dir) }
        let pb = InMemoryGridPasteboard(text: try snapGridFixtureText(goldenMac))
        let (snap, _) = try makeModule(dir, pasteboard: pb)
        let target = fakeDisplay()
        let first = try snap.pasteGridPlan(onto: target)
        _ = snap.applyGridPlan(first)
        let second = try snap.pasteGridPlan(onto: target)
        XCTAssertEqual(second.replaces?.id, first.layout.id)
        _ = snap.applyGridPlan(second)
        XCTAssertEqual(snap.pendingUndo?.previousLayoutId, first.layout.id)
        _ = snap.undoLastGridChange()
        XCTAssertEqual(snap.store.library.activeLayout(for: target.key)?.id, first.layout.id)
    }

    func testCopyInactiveToConnectedHasUndo() throws {
        let dir = makeUniqueTempDir("module")
        defer { try? FileManager.default.removeItem(at: dir) }
        let (snap, home) = try makeModule(dir, pasteboard: InMemoryGridPasteboard())
        let inactive = try XCTUnwrap(snap.inactiveDisplays.first { $0.key == awayKey })
        let target = fakeDisplay()
        let m = snap.copyInactive(inactive, to: target)
        XCTAssertFalse(m.isError, m.text)
        XCTAssertTrue(m.offersUndo)
        let copied = try XCTUnwrap(snap.store.library.activeLayout(for: target.key))
        XCTAssertNotEqual(copied.id, home.id)
        XCTAssertTrue(copied.fits(in: target.geometry.usablePixelRect))
        _ = snap.undoLastGridChange()
        XCTAssertNil(snap.store.library.activeLayout(for: target.key))
        // The inactive screen's own grid is untouched.
        XCTAssertEqual(snap.store.library.activeLayout(for: awayKey)?.id, home.id)
    }

    func testPasteErrorsAreFriendly() throws {
        let dir = makeUniqueTempDir("module")
        defer { try? FileManager.default.removeItem(at: dir) }
        let pb = InMemoryGridPasteboard()
        let (snap, _) = try makeModule(dir, pasteboard: pb)
        XCTAssertThrowsError(try snap.pasteGridPlan(onto: fakeDisplay())) { XCTAssertEqual($0 as? SnapGridError, .empty) }
        pb.text = "Just some notes"
        XCTAssertThrowsError(try snap.pasteGridPlan(onto: fakeDisplay())) { XCTAssertEqual($0 as? SnapGridError, .notAGrid) }
        pb.text = try snapGridFixtureText(goldenWindows)
        XCTAssertThrowsError(try snap.pasteGridPlan(onto: fakeDisplay(name: "Studio", pixels: (2560, 1440)))) {
            XCTAssertEqual(($0 as? LocalizedError)?.errorDescription,
                           "This grid is for a 3840 × 2160 px screen, but “Studio” is 2560 × 1440 px. A grid can only be copied to a screen with the same pixel size.")
        }
    }

    func testCopyTargetsForInactiveArePixelSizeOnly() throws {
        let dir = makeUniqueTempDir("module")
        defer { try? FileManager.default.removeItem(at: dir) }
        let (snap, _) = try makeModule(dir, pasteboard: InMemoryGridPasteboard())
        let inactive = try XCTUnwrap(snap.inactiveDisplays.first { $0.key == awayKey })
        let same = snap.displays.filter { $0.key.pixelWidth == 3840 && $0.key.pixelHeight == 2160 }
        XCTAssertEqual(snap.copyTargets(forInactive: inactive).map(\.displayId), same.map(\.displayId))
        if same.isEmpty {
            XCTAssertNotNil(snap.copyUnavailableReason(forInactive: inactive))
        } else {
            XCTAssertNil(snap.copyUnavailableReason(forInactive: inactive))
        }
    }

    // MARK: Pasteboards

    func testInMemoryPasteboard() {
        let pb = InMemoryGridPasteboard()
        XCTAssertNil(pb.readText())
        XCTAssertTrue(pb.writeText("grid"))
        XCTAssertEqual(pb.readText(), "grid")
        XCTAssertEqual(pb.writes, 1)
    }

    /// A private named NSPasteboard: never the user's clipboard.
    func testSystemPasteboardRoundTripOnNamedPasteboard() throws {
        let named = NSPasteboard(name: NSPasteboard.Name("test-\(UUID().uuidString)"))
        defer { named.releaseGlobally() }
        let pb = SystemGridPasteboard(named)
        let text = try snapGridFixtureText(goldenMac)
        XCTAssertTrue(pb.writeText(text))
        XCTAssertTrue(named.types?.contains(NSPasteboard.PasteboardType("public.utf8-plain-text")) == true)
        let back = try XCTUnwrap(pb.readText())
        XCTAssertEqual(try SnapGridTransfer.decode(back), try SnapGridTransfer.decode(text))
    }
}
