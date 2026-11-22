import XCTest
@testable import NewborgCore

final class CrashReportHarvesterTests: XCTestCase {
    func testSelectsOnlyOurNewReportsOldestFirst() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        let files: [(name: String, modified: Date)] = [
            ("NewborgMacUtils-2026-11-22-101010.ips", t0.addingTimeInterval(30)),
            ("NewborgMacUtils-2026-11-22-090000.ips", t0.addingTimeInterval(10)),
            ("NewborgMacUtils_2026-11-21.hang", t0.addingTimeInterval(20)),
            ("NewborgMacUtils-old.ips", t0.addingTimeInterval(-5)),
            ("Safari-2026-11-22.ips", t0.addingTimeInterval(40)),
            ("NewborgMacUtils-notes.txt", t0.addingTimeInterval(50)),
        ]
        let picked = CrashReportHarvester.selectNew(files, after: t0).map(\.name)
        XCTAssertEqual(picked, ["NewborgMacUtils-2026-11-22-090000.ips", "NewborgMacUtils_2026-11-21.hang",
                                "NewborgMacUtils-2026-11-22-101010.ips"])
        XCTAssertEqual(CrashReportHarvester.kind(for: "a.ips"), "crash")
        XCTAssertEqual(CrashReportHarvester.kind(for: "a.spin"), "system-hang")
        XCTAssertEqual(CrashReportHarvester.kind(for: "a.diag"), "system-resource")
    }

    func testFirstRunImportsNothingThenCopiesNewReportsOnce() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nmu-harvest-\(UUID().uuidString)")
        let src = root.appendingPathComponent("DiagnosticReports")
        let out = root.appendingPathComponent("Logs")
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "nmu-harvest-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let log = DiagnosticsLog(directory: out)

        let old = src.appendingPathComponent("NewborgMacUtils-old.ips")
        try Data("old".utf8).write(to: old)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -100)], ofItemAtPath: old.path)
        XCTAssertEqual(CrashReportHarvester.harvest(from: src, into: log, defaults: defaults), 0)

        let new = src.appendingPathComponent("NewborgMacUtils-new.ips")
        try Data("{\"crash\":1}".utf8).write(to: new)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -10)], ofItemAtPath: new.path)
        XCTAssertEqual(CrashReportHarvester.harvest(from: src, into: log, defaults: defaults), 1)
        log.flush()
        XCTAssertEqual(CrashReportHarvester.harvest(from: src, into: log, defaults: defaults), 0)
        log.flush()

        let written = try FileManager.default.contentsOfDirectory(atPath: out.path).filter { $0.hasSuffix(".json") }
        XCTAssertEqual(written.count, 1)
        XCTAssertTrue(written[0].hasPrefix("crash-"))
        let obj = try JSONSerialization.jsonObject(with: Data(contentsOf: out.appendingPathComponent(written[0]))) as? [String: Any]
        XCTAssertEqual(obj?["source"] as? String, "DiagnosticReports/NewborgMacUtils-new.ips")
        XCTAssertEqual(obj?["report"] as? String, "{\"crash\":1}")
    }

    func testMissingDirectoryIsHarmless() {
        let missing = URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)")
        XCTAssertEqual(CrashReportHarvester.harvest(from: missing, into: DiagnosticsLog(directory: missing), defaults: .standard), 0)
    }
}
