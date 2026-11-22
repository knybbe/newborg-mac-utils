import Foundation
import IOKit

/// Read-only IORegistry diagnostics for host-port fingerprint research (spec §9). Uses only public
/// IOKit lookups, never control calls. Results are hints with "unverified" confidence until
/// repeatability is proven on Kim's hardware; nothing here drives automatic decisions.
public enum IORegistryProbe {
    public struct Framebuffer: Equatable {
        public var path: String
        public var isExternal: Bool?
        public var vendorId: Int?
        public var productId: Int?
        public var serial: Int?
    }

    public static func framebuffers() -> [Framebuffer] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleCLCD2"), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var out: [Framebuffer] = []
        while case let s = IOIteratorNext(iterator), s != 0 {
            defer { IOObjectRelease(s) }
            var pathBuf = [CChar](repeating: 0, count: 1024)
            let path = IORegistryEntryGetPath(s, kIOServicePlane, &pathBuf) == KERN_SUCCESS ? String(decoding: pathBuf.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self) : "?"
            var fb = Framebuffer(path: path)
            if let ext = IORegistryEntryCreateCFProperty(s, "external" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool {
                fb.isExternal = ext
            }
            if let attrs = IORegistryEntryCreateCFProperty(s, "DisplayAttributes" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
               let p = attrs["ProductAttributes"] as? [String: Any] {
                fb.vendorId = p["LegacyManufacturerID"] as? Int
                fb.productId = p["ProductID"] as? Int
                fb.serial = p["SerialNumber"] as? Int
            }
            out.append(fb)
        }
        return out
    }

    /// Plain-text report. Serial numbers are redacted unless explicitly requested.
    public static func report(endpoints: [Endpoint], includeSerials: Bool = false) -> String {
        var lines = ["Newborg Mac Utils display diagnostics", "Generated \(ISO8601DateFormatter().string(from: Date()))", ""]
        lines.append("Online displays (Core Graphics):")
        for e in endpoints {
            let serial = includeSerials ? String(e.identity.serial) : (e.identity.serial == 0 ? "none" : "present (redacted)")
            lines.append("• \(e.name) — id \(e.displayId), vendor \(e.identity.vendorId), product \(e.identity.productId), serial \(serial), built-in \(e.isBuiltin), bounds \(Int(e.bounds.minX)),\(Int(e.bounds.minY)) \(Int(e.bounds.width))×\(Int(e.bounds.height))\(e.mirrorOf.map { ", mirrors \($0)" } ?? "")")
        }
        lines.append("")
        lines.append("Framebuffers (IORegistry, read-only, port identity UNVERIFIED):")
        for f in framebuffers() {
            let serial = includeSerials ? f.serial.map(String.init) ?? "–" : (f.serial == nil ? "–" : "redacted")
            lines.append("• \(f.path)")
            lines.append("    external \(f.isExternal.map(String.init) ?? "?"), vendor \(f.vendorId.map(String.init) ?? "–"), product \(f.productId.map(String.init) ?? "–"), serial \(serial)")
        }
        return lines.joined(separator: "\n")
    }
}
