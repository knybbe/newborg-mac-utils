import Foundation
import XCTest
@testable import NewborgCore

@MainActor
final class DiagnosticsLogTests: XCTestCase {
    private func makeTempDir() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("NewborgDiagnosticsLogTests-\(UUID().uuidString)", isDirectory: true)
    }

    // MARK: - Pure rotation planner

    func testRotationVictimsKeepsNewestMaxFiles() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let files = (0..<10).map { i in
            DiagnosticsLog.LogFile(
                name: String(format: "hang-%02d.json", i),
                size: 100,
                modified: base.addingTimeInterval(Double(i))
            )
        }

        let victims = DiagnosticsLog.rotationVictims(files, maxFiles: 4, maxBytes: 1_000_000)
        XCTAssertEqual(victims.count, 6)
        XCTAssertEqual(Set(victims.map(\.name)), Set((0..<6).map { String(format: "hang-%02d.json", $0) }))
    }

    func testRotationVictimsCapsTotalBytesOldestFirst() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        // 5 files of 1,000 bytes each; maxBytes = 2,500 -> keeps newest 2 (indices 4 and 3), deletes 2, 1, 0.
        let files = (0..<5).map { i in
            DiagnosticsLog.LogFile(
                name: "hang-\(i).json",
                size: 1_000,
                modified: base.addingTimeInterval(Double(i))
            )
        }

        let victims = DiagnosticsLog.rotationVictims(files, maxFiles: 10, maxBytes: 2_500)
        XCTAssertEqual(Set(victims.map(\.name)), ["hang-0.json", "hang-1.json", "hang-2.json"])
    }

    func testRotationVictimsAlwaysKeepsNewestEvenWhenOverMaxBytes() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let files = [
            DiagnosticsLog.LogFile(name: "old.json", size: 500, modified: base),
            DiagnosticsLog.LogFile(name: "huge-newest.json", size: 10_000, modified: base.addingTimeInterval(10)),
        ]

        let victims = DiagnosticsLog.rotationVictims(files, maxFiles: 10, maxBytes: 1_000)
        XCTAssertEqual(victims.map(\.name), ["old.json"])
    }

    func testRotationVictimsBreaksDateTiesByNameDescending() {
        let sameDate = Date(timeIntervalSince1970: 1_700_000_000)
        let files = [
            DiagnosticsLog.LogFile(name: "hang-20260101T000001.000Z.json", size: 100, modified: sameDate),
            DiagnosticsLog.LogFile(name: "hang-20260101T000002.000Z.json", size: 100, modified: sameDate),
            DiagnosticsLog.LogFile(name: "hang-20260101T000003.000Z.json", size: 100, modified: sameDate),
        ]

        let victims = DiagnosticsLog.rotationVictims(files, maxFiles: 2, maxBytes: 1_000)
        XCTAssertEqual(victims.map(\.name), ["hang-20260101T000001.000Z.json"])
    }

    // MARK: - Filesystem rotation & writing in temp directory

    func testDiskRotationKeepsNewestMaxFilesAndIgnoresNonJSON() throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let log = DiagnosticsLog(directory: dir)
        XCTAssertNotNil(log.ensureDirectory())

        // Non-JSON file in the same directory must not be touched by rotation.
        let noteURL = dir.appendingPathComponent("notes.txt")
        try Data("keep me".utf8).write(to: noteURL)

        let totalToWrite = DiagnosticsLog.maxFiles + 6
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        for i in 0..<totalToWrite {
            let date = baseDate.addingTimeInterval(Double(i))
            log.write(kind: "hang", object: ["seq": i], date: date)
        }
        log.flush()

        let fm = FileManager.default
        let contents = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        let jsonFiles = contents.filter { $0.pathExtension == "json" }.map(\.lastPathComponent).sorted()

        XCTAssertEqual(jsonFiles.count, DiagnosticsLog.maxFiles)
        XCTAssertTrue(fm.fileExists(atPath: noteURL.path))

        // Verify the newest maxFiles reports were kept (exact filenames for indices 6..<36).
        let expectedKept = (6..<totalToWrite).map { i in
            DiagnosticsLog.fileName(kind: "hang", date: baseDate.addingTimeInterval(Double(i))) + ".json"
        }.sorted()
        XCTAssertEqual(jsonFiles, expectedKept)
    }

    func testDiskRotationCapsTotalBytes() throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let log = DiagnosticsLog(directory: dir)
        let chunkSize = 1_200_000 // 1.2 MB each; 4 fit in 5 MiB (5,242,880 B), 5 exceed it.
        let payload = Data(repeating: 0x20, count: chunkSize)
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

        for i in 0..<6 {
            let date = baseDate.addingTimeInterval(Double(i))
            log.write(kind: "sample", json: payload, date: date)
        }
        log.flush()

        let fm = FileManager.default
        let urls = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles])
            .filter { $0.pathExtension == "json" }

        let totalBytes = try urls.reduce(0) { sum, url in
            sum + (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        }

        XCTAssertEqual(urls.count, 4)
        XCTAssertLessThanOrEqual(totalBytes, DiagnosticsLog.maxBytes)

        let keptNames = Set(urls.map(\.lastPathComponent))
        for i in 2..<6 {
            let expected = DiagnosticsLog.fileName(kind: "sample", date: baseDate.addingTimeInterval(Double(i))) + ".json"
            XCTAssertTrue(keptNames.contains(expected), "Expected newest report \(expected) to be kept")
        }
    }

    func testWriteSynchronouslyAndFileNameFormatting() throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let log = DiagnosticsLog(directory: dir)
        let fixedDate = Date(timeIntervalSince1970: 1_700_000_000.123)

        let url1 = log.writeSynchronously(kind: "crash", object: ["reason": "boom"], date: fixedDate)
        let url2 = log.writeSynchronously(kind: "crash", object: ["reason": "boom-2"], date: fixedDate)
        XCTAssertNotNil(url1)
        XCTAssertNotNil(url2)
        XCTAssertNotEqual(url1, url2) // same timestamp gets -1 suffix

        let unwrappedURL1 = try XCTUnwrap(url1)
        let data = try Data(contentsOf: unwrappedURL1)
        let decoded = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        XCTAssertEqual(decoded?["reason"] as? String, "boom")

        // Invalid JSON object (contains NaN) is rejected and returns nil.
        XCTAssertNil(log.writeSynchronously(kind: "crash", object: ["bad": Double.nan], date: fixedDate))

        // Kind sanitization & timestamp edge cases.
        XCTAssertEqual(
            DiagnosticsLog.fileName(kind: "a/b:c d", date: Date(timeIntervalSince1970: 0)),
            "a_b_c_d-19700101T000000.000Z"
        )
        XCTAssertEqual(
            DiagnosticsLog.fileName(kind: "", date: Date(timeIntervalSince1970: 0)),
            "report-19700101T000000.000Z"
        )
        XCTAssertEqual(DiagnosticsLog.timestamp(Date(timeIntervalSince1970: .infinity)), "19700101T000000.000Z")
    }
}
