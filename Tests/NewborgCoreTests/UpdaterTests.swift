import XCTest
@testable import NewborgCore

@MainActor
final class UpdaterTests: XCTestCase {
    func testOrdering() {
        XCTAssertLessThan(SemVer("1.2.3")!, SemVer("1.10.0")!)
        XCTAssertLessThan(SemVer("1.0.0-beta")!, SemVer("1.0.0")!)
        XCTAssertLessThan(SemVer("1.0.0-alpha.2")!, SemVer("1.0.0-alpha.10")!)
        XCTAssertLessThan(SemVer("1.0.0-alpha")!, SemVer("1.0.0-alpha.1")!)
        XCTAssertEqual(SemVer("1.0.0+build.5"), SemVer("1.0.0"))
    }

    func testStrictParsing() {
        for bad in ["v1.2.3", "1.2", "1.2.3-", "01.2.3", "1.2.3-01", "1.2.3.4", "", "1.2.x"] {
            XCTAssertNil(SemVer(bad), bad)
        }
    }

    func manifest(version: String = "0.2.0", url: String = "https://knybbe.github.io/newborg-labs/apple/newborg-mac-utils/NewborgMacUtils-0.2.0.dmg",
                  sha: String = String(repeating: "a", count: 64), minOS: String = "13.0") -> UpdateManifest {
        UpdateManifest(schemaVersion: 1, version: version, minimumMacOS: minOS, releaseNotes: "Notes", dmgURL: URL(string: url)!, sha256: sha)
    }

    func testManifestValidation() {
        XCTAssertNoThrow(try manifest().validate())
        XCTAssertThrowsError(try manifest(url: "http://example.com/a.dmg").validate())
        XCTAssertThrowsError(try manifest(sha: String(repeating: "a", count: 63)).validate())
        XCTAssertThrowsError(try manifest(sha: String(repeating: "A", count: 64)).validate())
        XCTAssertThrowsError(try manifest(version: "latest").validate())
    }

    func testEvaluate() {
        let os = OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0)
        XCTAssertEqual(Updater.evaluate(manifest(), current: "0.1.0", os: os), .available(manifest()))
        XCTAssertEqual(Updater.evaluate(manifest(), current: "0.2.0", os: os), .upToDate(current: "0.2.0"))
        XCTAssertEqual(Updater.evaluate(manifest(minOS: "15.1"), current: "0.1.0", os: os), .needsNewerMacOS(manifest(minOS: "15.1")))
    }
}
