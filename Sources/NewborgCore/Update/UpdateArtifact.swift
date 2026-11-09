import CryptoKit
import Foundation

/// Helpers for the manual update path: verify a downloaded Newborg Mac Utils DMG, then clear
/// **only** `com.apple.quarantine` on that artifact (and an optional staged `.app`). Never touches
/// unrelated downloads, Gatekeeper policy, or code signatures.
public enum UpdateArtifact {
    public static let quarantineAttribute = "com.apple.quarantine"

    public enum Error: Swift.Error, Equatable {
        case checksumMismatch
        case clearQuarantineFailed
        case downloadFailed(String)
        case notAFile
    }

    public static func sha256Hex(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1024 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public static func verifyChecksum(of url: URL, expected: String) throws {
        let actual = try sha256Hex(of: url)
        guard actual == expected.lowercased() else { throw Error.checksumMismatch }
    }

    /// Removes `com.apple.quarantine` from `url` (file or directory). Leaves every other xattr alone.
    public static func clearQuarantine(at url: URL) throws {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { throw Error.notAFile }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        // -d on the attribute; -r if directory (staged .app). Confined to this path only.
        if isDir.boolValue {
            proc.arguments = ["-dr", quarantineAttribute, url.path]
        } else {
            proc.arguments = ["-d", quarantineAttribute, url.path]
        }
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {
            throw Error.clearQuarantineFailed
        }
        // xattr returns 1 when the attribute was already absent — treat as success.
        if proc.terminationStatus != 0 && proc.terminationStatus != 1 {
            throw Error.clearQuarantineFailed
        }
    }

    /// Downloads `manifest.dmgURL` to a temp file, verifies SHA-256, clears quarantine on the DMG,
    /// and returns its URL. Does not install or re-sign. Caller opens/reveals the file.
    public static func downloadAndPrepare(manifest: UpdateManifest,
                                          session: URLSession = .shared,
                                          to directory: URL = FileManager.default.temporaryDirectory) async throws -> URL {
        try manifest.validate()
        var req = URLRequest(url: manifest.dmgURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120)
        req.setValue("NewborgMacUtils/\(Updater.currentVersion)", forHTTPHeaderField: "User-Agent")
        let (temp, resp): (URL, URLResponse)
        do {
            (temp, resp) = try await session.download(for: req)
        } catch {
            throw Error.downloadFailed(error.localizedDescription)
        }
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw Error.downloadFailed("The update server answered \((resp as? HTTPURLResponse)?.statusCode ?? -1).")
        }
        let dest = directory.appendingPathComponent("NewborgMacUtils-\(manifest.version).dmg")
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: temp, to: dest)
        do {
            try verifyChecksum(of: dest, expected: manifest.sha256)
        } catch {
            try? FileManager.default.removeItem(at: dest)
            throw error
        }
        try clearQuarantine(at: dest)
        return dest
    }

    /// After the user (or caller) has copied/staged `Newborg Mac Utils.app`, clear quarantine on that
    /// bundle only. Does not modify Gatekeeper defaults or other apps.
    public static func clearQuarantineOnStagedApp(at appURL: URL) throws {
        guard appURL.pathExtension == "app" else { throw Error.notAFile }
        try clearQuarantine(at: appURL)
    }


    /// Mounts a verified DMG read-only, copies `Newborg Mac Utils.app` to `stagingDirectory`,
    /// clears quarantine on that staged copy only, then detaches. Leaves the DMG untouched aside
    /// from any prior `clearQuarantine`. Returns the staged `.app` URL.
    public static func stageApp(fromDMG dmg: URL,
                                stagingDirectory: URL = FileManager.default.temporaryDirectory) throws -> URL {
        let mount = stagingDirectory.appendingPathComponent("nmu-mnt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: mount) }

        let attach = Process()
        attach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        attach.arguments = ["attach", dmg.path, "-nobrowse", "-readonly", "-mountpoint", mount.path]
        attach.standardOutput = FileHandle.nullDevice
        attach.standardError = FileHandle.nullDevice
        try attach.run(); attach.waitUntilExit()
        guard attach.terminationStatus == 0 else { throw Error.downloadFailed("Couldn’t open the disk image.") }
        defer {
            let detach = Process()
            detach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            detach.arguments = ["detach", mount.path, "-quiet"]
            detach.standardOutput = FileHandle.nullDevice
            detach.standardError = FileHandle.nullDevice
            try? detach.run(); detach.waitUntilExit()
        }

        let appName = "Newborg Mac Utils.app"
        let src = mount.appendingPathComponent(appName)
        guard FileManager.default.fileExists(atPath: src.path) else {
            throw Error.downloadFailed("The disk image has no Newborg Mac Utils.app.")
        }
        let dest = stagingDirectory.appendingPathComponent(appName)
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.copyItem(at: src, to: dest)
        try clearQuarantineOnStagedApp(at: dest)
        return dest
    }

}
