import XCTest
import NewborgCore
@testable import SnapModule

func makeUniqueTempDir(_ label: String) -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("newborg-tests-\(label)-\(UUID().uuidString)", isDirectory: true)
}

private func catalogKey(_ n: Int) -> DisplayLayoutKey {
    DisplayLayoutKey(vendorId: UInt32(n), productId: 1, pixelWidth: 1920, pixelHeight: 1080,
                     logicalWidth: 1920, logicalHeight: 1080, rotationDegrees: 0)
}

@MainActor
final class DisplayCatalogTests: XCTestCase {
    func testMissingFileIsEmptyAndNotCreated() {
        let dir = makeUniqueTempDir("catalog")
        defer { try? FileManager.default.removeItem(at: dir) }
        let c = DisplayCatalog(directory: dir)
        XCTAssertTrue(c.entries.isEmpty)
        XCTAssertFalse(c.loadedCorrupt)
        XCTAssertNil(c.name(for: key4K))
        XCTAssertFalse(FileManager.default.fileExists(atPath: c.url.path))
        XCTAssertEqual(c.url.lastPathComponent, "display-catalog.json")
    }

    func testUTF8BOMIsTolerated() throws {
        let dir = makeUniqueTempDir("catalog")
        defer { try? FileManager.default.removeItem(at: dir) }
        var c = DisplayCatalog(directory: dir)
        XCTAssertTrue(c.record([(key: key4K, name: "Bom Screen")]))
        let json = try Data(contentsOf: c.url)
        try (Data([0xEF, 0xBB, 0xBF]) + json).write(to: c.url)
        let again = DisplayCatalog(directory: dir)
        XCTAssertFalse(again.loadedCorrupt)
        XCTAssertEqual(again.name(for: key4K), "Bom Screen")
    }

    func testRecordPersistsAndReloads() throws {
        let dir = makeUniqueTempDir("catalog")
        defer { try? FileManager.default.removeItem(at: dir) }
        var c = DisplayCatalog(directory: dir)
        XCTAssertTrue(c.record([(key: key4K, name: "  DELL U4320Q ")]))
        let again = DisplayCatalog(directory: dir)
        XCTAssertEqual(again.name(for: key4K), "DELL U4320Q")
        // On-disk shape of the spec.
        let doc = try JSONDecoder().decode(DisplayCatalogDocument.self, from: Data(contentsOf: c.url))
        XCTAssertEqual(doc.schemaVersion, 1)
        XCTAssertEqual(doc.displays, [DisplayCatalogEntry(key: key4K, name: "DELL U4320Q")])
    }

    func testOnlyWritesWhenSomethingChanged() throws {
        let dir = makeUniqueTempDir("catalog")
        defer { try? FileManager.default.removeItem(at: dir) }
        var c = DisplayCatalog(directory: dir)
        XCTAssertTrue(c.record([(key: key4K, name: "DELL U4320Q")]))
        try FileManager.default.removeItem(at: c.url)
        // Same name again: no change, so no write (the deleted file stays deleted).
        XCTAssertFalse(c.record([(key: key4K, name: "DELL U4320Q")]))
        XCTAssertFalse(c.record([]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: c.url.path))
        // A renamed screen is a change.
        XCTAssertTrue(c.record([(key: key4K, name: "DELL U4320QE")]))
        XCTAssertEqual(DisplayCatalog(directory: dir).name(for: key4K), "DELL U4320QE")
    }

    func testBlankNamesAreIgnoredAndFirstOfIdenticalScreensWins() {
        let dir = makeUniqueTempDir("catalog")
        defer { try? FileManager.default.removeItem(at: dir) }
        var c = DisplayCatalog(directory: dir)
        XCTAssertFalse(c.record([(key: key4K, name: "   ")]))
        XCTAssertTrue(c.record([(key: key4K, name: "Left"), (key: key4K, name: "Right")]))
        XCTAssertEqual(c.name(for: key4K), "Left")
    }

    func testCorruptFileIsEmptyAndLeftUntouched() throws {
        let dir = makeUniqueTempDir("catalog")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(DisplayCatalog.fileName)
        let garbage = Data("{oops".utf8)
        try garbage.write(to: url)
        var c = DisplayCatalog(directory: dir)
        XCTAssertTrue(c.entries.isEmpty)
        XCTAssertTrue(c.loadedCorrupt)
        XCTAssertFalse(c.record([]))
        XCTAssertEqual(try Data(contentsOf: url), garbage)
        // A real update replaces it.
        XCTAssertTrue(c.record([(key: key4K, name: "DELL U4320Q")]))
        XCTAssertFalse(c.loadedCorrupt)
        XCTAssertEqual(DisplayCatalog(directory: dir).name(for: key4K), "DELL U4320Q")
    }

    func testNewerSchemaFileIsIgnoredLikeCorrupt() throws {
        let dir = makeUniqueTempDir("catalog")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(DisplayCatalog.fileName)
        try Data(#"{"schemaVersion": 2, "displays": []}"#.utf8).write(to: url)
        let c = DisplayCatalog(directory: dir)
        XCTAssertTrue(c.loadedCorrupt)
        XCTAssertTrue(c.entries.isEmpty)
    }

    func testCapEvictsOldest() {
        let dir = makeUniqueTempDir("catalog")
        defer { try? FileManager.default.removeItem(at: dir) }
        var c = DisplayCatalog(directory: dir)
        for n in 1...(DisplayCatalog.maxEntries + 5) {
            c.record([(key: catalogKey(n), name: "Screen \(n)")])
        }
        XCTAssertEqual(c.entries.count, DisplayCatalog.maxEntries)
        for n in 1...5 { XCTAssertNil(c.name(for: catalogKey(n))) }
        XCTAssertEqual(c.name(for: catalogKey(6)), "Screen 6")
        XCTAssertEqual(c.name(for: catalogKey(DisplayCatalog.maxEntries + 5)), "Screen \(DisplayCatalog.maxEntries + 5)")
        XCTAssertEqual(DisplayCatalog(directory: dir).entries.count, DisplayCatalog.maxEntries)
    }
}
