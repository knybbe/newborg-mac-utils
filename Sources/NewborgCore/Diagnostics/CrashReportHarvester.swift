import Foundation
import os

/// Copies this app's system crash / hang reports (`~/Library/Logs/DiagnosticReports/NewborgMacUtils*`,
/// written by ReportCrash and spindump) into `DiagnosticsLog` as `crash` / `system-hang` reports,
/// once per launch, on a background queue, a minute after launch (out of the way of startup).
///
/// Replaces a MetricKit subscriber: linking MetricKit loaded the framework at launch and cost
/// ~0.3 MB resident memory for good, while the same crash reports are already on disk.
/// Each system report is copied once (newest modification date remembered in UserDefaults),
/// truncated to 256 KB, and rotated with the other reports.
public enum CrashReportHarvester {
    static let lastHarvestKey = "diagnostics.harvest.lastModified"
    static let maxReportBytes = 256 * 1024
    /// System report extensions: crash (.ips/.crash), hang/spin (.hang/.spin), resource (.diag).
    static let extensions: Set<String> = ["ips", "crash", "hang", "spin", "diag"]

    public static var systemReportsDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/DiagnosticReports", isDirectory: true)
    }

    /// Schedules one harvest `delay` seconds from now. Never blocks the caller.
    public static func harvestSoon(delay: TimeInterval = 60, log reports: DiagnosticsLog = .shared) {
        DispatchQueue.global(qos: .background).asyncAfter(deadline: .now() + delay) {
            harvest(from: systemReportsDirectory, into: reports, defaults: .standard)
        }
    }

    /// Pure selection: our reports newer than `after`, oldest first. Testable.
    static func selectNew(_ files: [(name: String, modified: Date)], after: Date?) -> [(name: String, modified: Date)] {
        files.filter { f in
            f.name.hasPrefix("NewborgMacUtils")
                && extensions.contains((f.name as NSString).pathExtension.lowercased())
                && (after.map { f.modified > $0 } ?? true)
        }
        .sorted { $0.modified < $1.modified }
    }

    static func kind(for name: String) -> String {
        switch (name as NSString).pathExtension.lowercased() {
        case "hang", "spin": return "system-hang"
        case "diag": return "system-resource"
        default: return "crash"
        }
    }

    @discardableResult
    static func harvest(from dir: URL, into reports: DiagnosticsLog, defaults: UserDefaults) -> Int {
        let fm = FileManager.default
        // Names only (DiagnosticReports can hold hundreds of other apps' reports); stat just ours.
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return 0 }
        let files: [(name: String, modified: Date)] = names.filter { $0.hasPrefix("NewborgMacUtils") }.compactMap { n in
            guard let d = (try? fm.attributesOfItem(atPath: dir.appendingPathComponent(n).path))?[.modificationDate] as? Date else { return nil }
            return (n, d)
        }
        let last = defaults.object(forKey: lastHarvestKey) as? Date
        // First run: remember the newest existing report but do not import history.
        guard let after = last else {
            if let newest = files.map(\.modified).max() { defaults.set(newest, forKey: lastHarvestKey) }
            else { defaults.set(Date(), forKey: lastHarvestKey) }
            return 0
        }
        let picked = selectNew(files, after: after)
        for f in picked {
            guard let h = try? FileHandle(forReadingFrom: dir.appendingPathComponent(f.name)) else { continue }
            let data = (try? h.read(upToCount: maxReportBytes)) ?? nil
            try? h.close()
            var info = DiagnosticsLog.baseInfo(kind: kind(for: f.name))
            info["source"] = "DiagnosticReports/" + f.name
            info["sourceModified"] = ISO8601DateFormatter().string(from: f.modified)
            info["report"] = data.map { String(decoding: $0, as: UTF8.self) } ?? "unreadable"
            reports.write(kind: kind(for: f.name), object: info, date: f.modified)
        }
        if let newest = picked.last?.modified { defaults.set(newest, forKey: lastHarvestKey) }
        if !picked.isEmpty {
            let n = picked.count
            Logger(subsystem: "fi.iki.kny.NewborgMacUtils", category: "diagnostics")
                .notice("Copied \(n, privacy: .public) system diagnostic report(s)")
        }
        return picked.count
    }
}
