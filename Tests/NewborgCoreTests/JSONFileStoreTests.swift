import XCTest
@testable import NewborgCore

@MainActor
final class JSONFileStoreTests: XCTestCase {
    struct Doc: Codable, Equatable { var n: Int }
    var dir: URL!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testMissingFileLoadsNil() throws {
        XCTAssertNil(try JSONFileStore<Doc>(url: dir.appendingPathComponent("a.json")).load())
    }

    func testRoundTripAndBackup() throws {
        let s = JSONFileStore<Doc>(url: dir.appendingPathComponent("a.json"))
        try s.save(Doc(n: 1))
        try s.save(Doc(n: 2))
        XCTAssertEqual(try s.load(), Doc(n: 2))
        XCTAssertEqual(try s.loadLastKnownGood(), Doc(n: 1))
    }

    func testCorruptLiveFileThrowsAndKeepsBackup() throws {
        let s = JSONFileStore<Doc>(url: dir.appendingPathComponent("a.json"))
        try s.save(Doc(n: 1))
        try s.save(Doc(n: 2))
        try Data("{oops".utf8).write(to: s.url)
        XCTAssertThrowsError(try s.load())
        XCTAssertEqual(try s.loadLastKnownGood(), Doc(n: 1))
        // Saving over a corrupt file must not replace the good backup with garbage.
        try s.save(Doc(n: 3))
        XCTAssertEqual(try s.loadLastKnownGood(), Doc(n: 1))
        XCTAssertEqual(try s.load(), Doc(n: 3))
    }

    func testValidationBlocksSave() {
        struct Bad: Error {}
        let s = JSONFileStore<Doc>(url: dir.appendingPathComponent("a.json"), validate: { if $0.n < 0 { throw Bad() } })
        XCTAssertThrowsError(try s.save(Doc(n: -1)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: s.url.path))
    }
}
