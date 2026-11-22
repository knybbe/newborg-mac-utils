import Foundation
import os

/// JSON crash / hang / MetricKit reports under `~/Library/Logs/NewborgMacUtils/`, named
/// `<kind>-<ISO 8601 UTC, basic format>.json` (e.g. `hang-20261122T101530.123Z.json`; the basic
/// format avoids `:` in file names, which Finder shows as `/`).
///
/// All file IO runs on one utility serial queue, never on the caller's thread, except
/// `writeSynchronously` (crash paths only). Rotation after every write keeps the newest
/// `maxFiles` reports and at most `maxBytes` in total (oldest deleted first). IO errors are logged,
/// never thrown.
public final class DiagnosticsLog: Sendable {
    public static let shared = DiagnosticsLog()

    public static let maxFiles = 30
    public static let maxBytes = 5 * 1024 * 1024

    public static var defaultDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/NewborgMacUtils", isDirectory: true)
    }

    public let directory: URL
    private let queue = DispatchQueue(label: "fi.iki.kny.NewborgMacUtils.diagnostics-log", qos: .utility)
    private let log = Logger(subsystem: "fi.iki.kny.NewborgMacUtils", category: "diagnostics")

    public init(directory: URL = DiagnosticsLog.defaultDirectory) {
        self.directory = directory
    }

    // MARK: Writing

    /// Writes `json` asynchronously, then rotates.
    public func write(kind: String, json: Data, date: Date = Date()) {
        queue.async { [self] in
            _ = store(kind: kind, json: json, date: date)
            rotateNow()
        }
    }

    /// Serializes `object` (JSON-compatible values only) on the caller's thread, then writes it
    /// asynchronously. Invalid objects are logged and dropped.
    public func write(kind: String, object: [String: Any], date: Date = Date()) {
        guard let data = Self.encode(object) else {
            log.error("Diagnostics report \(kind, privacy: .public) is not valid JSON; dropped")
            return
        }
        write(kind: kind, json: data, date: date)
    }

    /// Crash paths only (uncaught exception): writes on the calling thread and returns the file.
    @discardableResult
    public func writeSynchronously(kind: String, object: [String: Any], date: Date = Date()) -> URL? {
        guard let data = Self.encode(object) else { return nil }
        return store(kind: kind, json: data, date: date)
    }

    /// Runs rotation on the log queue.
    public func rotate() { queue.async { [self] in rotateNow() } }

    /// Blocks until queued writes are done (tests, and before a deliberate exit).
    public func flush() { queue.sync {} }

    /// Creates the directory if needed. Returns it, or nil when it cannot be created.
    @discardableResult
    public func ensureDirectory() -> URL? {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return directory
        } catch {
            log.error("Couldn’t create \(self.directory.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    // MARK: Internals

    static func encode(_ object: [String: Any]) -> Data? {
        guard JSONSerialization.isValidJSONObject(object) else { return nil }
        return try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    }

    private func store(kind: String, json: Data, date: Date) -> URL? {
        guard ensureDirectory() != nil else { return nil }
        let base = Self.fileName(kind: kind, date: date)
        var url = directory.appendingPathComponent(base + ".json")
        var n = 1
        while FileManager.default.fileExists(atPath: url.path), n < 100 {
            url = directory.appendingPathComponent("\(base)-\(n).json")
            n += 1
        }
        do {
            try json.write(to: url, options: .atomic)
            return url
        } catch {
            log.error("Couldn’t write \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private func rotateNow() {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard let urls = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys,
                                                     options: [.skipsHiddenFiles]) else { return }
        let files: [LogFile] = urls.compactMap { u in
            guard u.pathExtension == "json", let v = try? u.resourceValues(forKeys: Set(keys)),
                  v.isRegularFile == true else { return nil }
            return LogFile(name: u.lastPathComponent, size: v.fileSize ?? 0,
                           modified: v.contentModificationDate ?? .distantPast)
        }
        for victim in Self.rotationVictims(files, maxFiles: Self.maxFiles, maxBytes: Self.maxBytes) {
            do {
                try fm.removeItem(at: directory.appendingPathComponent(victim.name))
            } catch {
                log.error("Couldn’t rotate \(victim.name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    public struct LogFile: Equatable, Sendable {
        public var name: String
        public var size: Int
        public var modified: Date
        public init(name: String, size: Int, modified: Date) {
            self.name = name; self.size = size; self.modified = modified
        }
    }

    /// Files to delete: everything past the newest `maxFiles`, and the oldest files beyond
    /// `maxBytes` in total. The newest file is always kept, even if it alone exceeds `maxBytes`.
    public static func rotationVictims(_ files: [LogFile], maxFiles: Int, maxBytes: Int) -> [LogFile] {
        let newestFirst = files.sorted { a, b in
            a.modified != b.modified ? a.modified > b.modified : a.name > b.name
        }
        var kept = 0, bytes = 0
        var victims: [LogFile] = []
        for f in newestFirst {
            let size = max(0, f.size)
            if kept == 0 || (kept < maxFiles && bytes + size <= maxBytes) {
                kept += 1
                bytes += size
            } else {
                victims.append(f)
            }
        }
        return victims
    }

    /// `<kind>-YYYYMMDDTHHMMSS.mmmZ` in UTC. `kind` is reduced to `[A-Za-z0-9_-]`.
    public static func fileName(kind: String, date: Date) -> String {
        let safeKind = String(kind.unicodeScalars.map { s -> Character in
            CharacterSet.alphanumerics.contains(s) && s.isASCII || s == "-" || s == "_" ? Character(s) : "_"
        })
        return "\(safeKind.isEmpty ? "report" : safeKind)-\(timestamp(date))"
    }

    /// ISO 8601 basic format, UTC, milliseconds: `20261122T101530.123Z`.
    public static func timestamp(_ date: Date) -> String {
        let t = date.timeIntervalSince1970
        guard t.isFinite, abs(t) < 1e11 else { return "19700101T000000.000Z" }
        var secs = time_t(floor(t))
        let ms = min(999, max(0, Int(((t - floor(t)) * 1000).rounded(.down))))
        var parts = tm()
        gmtime_r(&secs, &parts)
        return String(format: "%04d%02d%02dT%02d%02d%02d.%03dZ", Int(parts.tm_year) + 1900, Int(parts.tm_mon) + 1,
                      Int(parts.tm_mday), Int(parts.tm_hour), Int(parts.tm_min), Int(parts.tm_sec), ms)
    }

    /// Extended ISO 8601 UTC for JSON bodies, e.g. `2026-11-22T10:15:30.123Z`.
    public static func isoString(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        f.timeZone = TimeZone(identifier: "UTC")
        return f.string(from: date)
    }

    /// Common fields for every report.
    public static func baseInfo(kind: String, date: Date = Date()) -> [String: Any] {
        let info = Bundle.main.infoDictionary ?? [:]
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return [
            "kind": kind,
            "time": isoString(date),
            "appVersion": (info["CFBundleShortVersionString"] as? String) ?? "?",
            "appBuild": (info["CFBundleVersion"] as? String) ?? "?",
            "macOS": "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
            "pid": Int(ProcessInfo.processInfo.processIdentifier),
        ]
    }
}
