import Foundation

/// Strict Semantic Versioning 2.0 (build metadata accepted and ignored for ordering).
public struct SemVer: Comparable, Hashable, Sendable, CustomStringConvertible {
    public let major: Int, minor: Int, patch: Int
    public let prerelease: [String]

    public init?(_ s: String) {
        var core = Substring(s)
        if let plus = core.firstIndex(of: "+") {
            let build = core[core.index(after: plus)...]
            guard !build.isEmpty, build.split(separator: ".", omittingEmptySubsequences: false).allSatisfy(SemVer.isIdent) else { return nil }
            core = core[..<plus]
        }
        var pre: [String] = []
        if let dash = core.firstIndex(of: "-") {
            let p = core[core.index(after: dash)...]
            let parts = p.split(separator: ".", omittingEmptySubsequences: false)
            guard !p.isEmpty, parts.allSatisfy({ SemVer.isIdent($0) && !SemVer.hasLeadingZeroNumber($0) }) else { return nil }
            pre = parts.map(String.init)
            core = core[..<dash]
        }
        let nums = core.split(separator: ".", omittingEmptySubsequences: false)
        guard nums.count == 3, nums.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCIIDigit) && !SemVer.hasLeadingZeroNumber($0) }),
              let a = Int(nums[0]), let b = Int(nums[1]), let c = Int(nums[2]) else { return nil }
        major = a; minor = b; patch = c; prerelease = pre
    }

    private static func isIdent(_ s: Substring) -> Bool {
        !s.isEmpty && s.allSatisfy { $0.isASCIIDigit || ($0.isASCII && $0.isLetter) || $0 == "-" }
    }
    private static func hasLeadingZeroNumber(_ s: Substring) -> Bool {
        s.count > 1 && s.first == "0" && s.allSatisfy(\.isASCIIDigit)
    }

    public static func < (l: SemVer, r: SemVer) -> Bool {
        if (l.major, l.minor, l.patch) != (r.major, r.minor, r.patch) {
            return (l.major, l.minor, l.patch) < (r.major, r.minor, r.patch)
        }
        if l.prerelease.isEmpty { return false }
        if r.prerelease.isEmpty { return true }
        for (a, b) in zip(l.prerelease, r.prerelease) where a != b {
            switch (Int(a), Int(b)) {
            case let (x?, y?): return x < y
            case (.some, nil): return true
            case (nil, .some): return false
            default: return a < b
            }
        }
        return l.prerelease.count < r.prerelease.count
    }

    public var description: String {
        "\(major).\(minor).\(patch)" + (prerelease.isEmpty ? "" : "-" + prerelease.joined(separator: "."))
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}

/// `version.json` served from the public Newborg Labs Pages mirror.
public struct UpdateManifest: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var version: String
    public var minimumMacOS: String
    public var releaseNotes: String
    public var dmgURL: URL
    public var sha256: String

    public enum Invalid: Error, Equatable { case schema, version, macOS, url, checksum }

    public func validate() throws {
        guard schemaVersion == 1 else { throw Invalid.schema }
        guard SemVer(version) != nil else { throw Invalid.version }
        guard UpdateManifest.parseOS(minimumMacOS) != nil else { throw Invalid.macOS }
        guard dmgURL.scheme == "https", dmgURL.host != nil else { throw Invalid.url }
        guard sha256.count == 64, sha256.allSatisfy({ $0.isHexDigit && !$0.isUppercase }) else { throw Invalid.checksum }
    }

    static func parseOS(_ s: String) -> OperatingSystemVersion? {
        let p = s.split(separator: ".").map { Int($0) }
        guard (1...3).contains(p.count), p.allSatisfy({ $0 != nil }) else { return nil }
        let v = p.compactMap { $0 }
        return OperatingSystemVersion(majorVersion: v[0], minorVersion: v.count > 1 ? v[1] : 0, patchVersion: v.count > 2 ? v[2] : 0)
    }
}

public enum UpdateCheckResult: Equatable, Sendable {
    case upToDate(current: String)
    case available(UpdateManifest)
    case needsNewerMacOS(UpdateManifest)
    case failed(String)
}

/// Manual update check only: no background polling, no silent download, no self-installation.
public enum Updater {
    public static let manifestURL = URL(string: "https://knybbe.github.io/newborg-labs/apple/newborg-mac-utils/version.json")!

    public static var currentVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.1.0"
    }

    public static func evaluate(_ m: UpdateManifest, current: String,
                                os: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> UpdateCheckResult {
        do { try m.validate() } catch { return .failed("The update information is not valid.") }
        guard let remote = SemVer(m.version), let local = SemVer(current) else { return .failed("Unknown version number.") }
        guard remote > local else { return .upToDate(current: current) }
        if let min = UpdateManifest.parseOS(m.minimumMacOS),
           (os.majorVersion, os.minorVersion, os.patchVersion) < (min.majorVersion, min.minorVersion, min.patchVersion) {
            return .needsNewerMacOS(m)
        }
        return .available(m)
    }

    public static func check(current: String = currentVersion, session: URLSession = .shared) async -> UpdateCheckResult {
        var req = URLRequest(url: manifestURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.setValue("NewborgMacUtils/\(current)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else { return .failed("No response from the update server.") }
            if http.statusCode == 404 { return .failed("No public release has been published yet.") }
            guard http.statusCode == 200 else { return .failed("The update server answered \(http.statusCode). Try again later.") }
            guard data.count < 256 * 1024 else { return .failed("The update information is too large.") }
            let m = try JSONDecoder().decode(UpdateManifest.self, from: data)
            return evaluate(m, current: current)
        } catch is DecodingError {
            return .failed("The update information could not be read.")
        } catch {
            return .failed("Couldn’t reach the update server. Check your connection and try again.")
        }
    }
}
