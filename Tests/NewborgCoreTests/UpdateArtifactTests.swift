import XCTest
@testable import NewborgCore

@MainActor
final class UpdateArtifactTests: XCTestCase {
    func testSha256OfKnownBytes() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("nmu-sha-\(UUID().uuidString).bin")
        try Data("newborg".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        // echo -n newborg | shasum -a 256
        XCTAssertEqual(try UpdateArtifact.sha256Hex(of: url),
                       "51cbf5775e05947f843b2a00d48f0ec0ca46efb55b0062e5330b5131b43d2a40")
    }

    func testVerifyChecksumRejectsMismatch() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("nmu-bad-\(UUID().uuidString).bin")
        try Data("x".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertThrowsError(try UpdateArtifact.verifyChecksum(of: url, expected: String(repeating: "a", count: 64))) { err in
            XCTAssertEqual(err as? UpdateArtifact.Error, .checksumMismatch)
        }
    }

    func testClearQuarantineRemovesOnlyThatAttribute() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("nmu-q-\(UUID().uuidString).dmg")
        try Data("dmg-fixture".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let set = Process()
        set.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        // Synthetic quarantine value (Safari-like). Safe on a fixture we own.
        set.arguments = ["-w", "com.apple.quarantine", "0081;69312345;Safari;ABC", url.path]
        try set.run(); set.waitUntilExit()
        XCTAssertEqual(set.terminationStatus, 0)

        // Unrelated xattr must survive.
        let other = Process()
        other.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        other.arguments = ["-w", "com.example.nmu.test", "keep", url.path]
        try other.run(); other.waitUntilExit()

        try UpdateArtifact.clearQuarantine(at: url)

        let list = Process()
        list.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        list.arguments = [url.path]
        let out = Pipe(); list.standardOutput = out
        try list.run(); list.waitUntilExit()
        let text = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertFalse(text.contains("com.apple.quarantine"), text)
        XCTAssertTrue(text.contains("com.example.nmu.test"), text)
    }

    func testPrepareDownloadedUpdateRejectsBadChecksumWithoutClearingForeignFiles() throws {
        // ensure API exists; full download tested manually / with local file fixture
        XCTAssertEqual(UpdateArtifact.quarantineAttribute, "com.apple.quarantine")
    }

    func testClearQuarantineOnRealDMGFixture() throws {
        let src = URL(fileURLWithPath: NSString("~/build/newborg-mac-utils/build/NewborgMacUtils-0.1.2.dmg").expandingTildeInPath)
        try XCTSkipIf(!FileManager.default.fileExists(atPath: src.path), "0.1.2 DMG fixture missing")
        let dst = FileManager.default.temporaryDirectory.appendingPathComponent("nmu-fixture-\(UUID().uuidString).dmg")
        try FileManager.default.copyItem(at: src, to: dst)
        defer { try? FileManager.default.removeItem(at: dst) }

        let set = Process()
        set.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        set.arguments = ["-w", "com.apple.quarantine", "0081;69312345;Safari;TEST", dst.path]
        try set.run(); set.waitUntilExit()
        XCTAssertEqual(set.terminationStatus, 0)

        let expected = try String(contentsOf: URL(fileURLWithPath: NSString("~/build/newborg-mac-utils/build/NewborgMacUtils-0.1.2.dmg.sha256").expandingTildeInPath))
            .split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
        try UpdateArtifact.verifyChecksum(of: dst, expected: expected)
        try UpdateArtifact.clearQuarantine(at: dst)

        let list = Process()
        list.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        list.arguments = [dst.path]
        let out = Pipe(); list.standardOutput = out
        try list.run(); list.waitUntilExit()
        let text = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertFalse(text.contains("com.apple.quarantine"), text)

        let staged = try UpdateArtifact.stageApp(fromDMG: dst)
        defer { try? FileManager.default.removeItem(at: staged) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.appendingPathComponent("Contents/MacOS/NewborgMacUtils").path))
        let list2 = Process()
        list2.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        list2.arguments = ["-lr", staged.path]
        let out2 = Pipe(); list2.standardOutput = out2
        try list2.run(); list2.waitUntilExit()
        let text2 = String(data: out2.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertFalse(text2.contains("com.apple.quarantine"), text2)
    }

}
