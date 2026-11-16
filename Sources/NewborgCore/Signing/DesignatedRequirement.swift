import Foundation

/// The stable designated requirement used when signing with the local “Newborg Mac Utils Local”
/// identity. TCC grants (Accessibility, Screen Recording, Input Monitoring) are matched against
/// this, not against a per-build cdhash.
public enum DesignatedRequirement {
    public static let bundleIdentifier = "fi.iki.kny.NewborgMacUtils"

    /// `designated => identifier "…" and certificate leaf = H"<40 lowercase hex>"`, or `nil` if
    /// `sha1Hex` is not a 40-digit SHA-1 (colons and spaces are ignored; hex is lowercased).
    public static func requirement(leafSHA1Hex sha1Hex: String) -> String? {
        let hex = sha1Hex.lowercased().filter(\.isHexDigit)
        guard hex.count == 40 else { return nil }
        return "designated => identifier \"\(bundleIdentifier)\" and certificate leaf = H\"\(hex)\""
    }
}
