import CoreGraphics
import Foundation

/// Current origins and mirroring of online displays, used for revert and readback.
public struct DisplaySnapshot: Equatable, Sendable {
    public var origins: [CGDirectDisplayID: CGPoint]
    public var mirrors: [CGDirectDisplayID: CGDirectDisplayID]
    public init(origins: [CGDirectDisplayID: CGPoint] = [:], mirrors: [CGDirectDisplayID: CGDirectDisplayID] = [:]) {
        self.origins = origins; self.mirrors = mirrors
    }
}

public struct DisplayBackendError: Error, Equatable, LocalizedError {
    public var step: String
    public var code: Int32
    public init(step: String, code: Int32) { self.step = step; self.code = code }
    public var errorDescription: String? { "macOS refused to \(step) (error \(code)). Nothing was changed." }
}

/// Public Quartz Display Services transaction, abstracted so tests can use a fake.
public protocol DisplayConfigBackend: AnyObject {
    func begin() throws
    func setMirror(_ display: CGDirectDisplayID, of master: CGDirectDisplayID?) throws
    func setOrigin(_ display: CGDirectDisplayID, to origin: CGPoint) throws
    func complete() throws
    func cancel()
    func snapshot() -> DisplaySnapshot
}

public enum DisplayArranger {
    /// Stages the whole plan in one transaction; any staging error cancels it so nothing applies.
    public static func apply(_ plan: DisplayPlan, backend: DisplayConfigBackend) throws {
        try backend.begin()
        do {
            for (d, m) in plan.mirrors.sorted(by: { $0.key < $1.key }) { try backend.setMirror(d, of: m) }
            for (d, o) in plan.origins.sorted(by: { $0.key < $1.key }) where plan.mirrors[d].flatMap({ $0 }) == nil {
                try backend.setOrigin(d, to: o)
            }
            try backend.complete()
        } catch {
            backend.cancel()
            throw error
        }
    }

    /// Displays whose effective origin or mirroring differs from the plan after applying.
    public static func mismatches(_ plan: DisplayPlan, actual: DisplaySnapshot) -> [CGDirectDisplayID] {
        var bad: [CGDirectDisplayID] = []
        for (d, m) in plan.mirrors {
            if actual.mirrors[d] != m { bad.append(d) }
        }
        for (d, o) in plan.origins where plan.mirrors[d].flatMap({ $0 }) == nil {
            if let a = actual.origins[d], a != o { bad.append(d) }
        }
        return Array(Set(bad)).sorted()
    }

    /// A plan that restores a previous snapshot (used by Undo and the 15-second auto-revert).
    public static func revertPlan(to s: DisplaySnapshot, arrangement: Arrangement) -> DisplayPlan {
        var p = DisplayPlan(arrangement: arrangement)
        for d in s.origins.keys { p.mirrors[d] = .some(s.mirrors[d]) }
        p.origins = s.origins
        return p
    }
}

/// The real backend: CGBeginDisplayConfiguration … CGCompleteDisplayConfiguration(.forSession).
public final class CGDisplayConfigBackend: DisplayConfigBackend {
    private var config: CGDisplayConfigRef?

    public init() {}

    public func begin() throws {
        var c: CGDisplayConfigRef?
        let e = CGBeginDisplayConfiguration(&c)
        guard e == .success, let c else { throw DisplayBackendError(step: "start a display change", code: e.rawValue) }
        config = c
    }

    public func setMirror(_ display: CGDirectDisplayID, of master: CGDirectDisplayID?) throws {
        let e = CGConfigureDisplayMirrorOfDisplay(config, display, master ?? kCGNullDirectDisplay)
        guard e == .success else { throw DisplayBackendError(step: master == nil ? "stop mirroring" : "mirror the screens", code: e.rawValue) }
    }

    public func setOrigin(_ display: CGDirectDisplayID, to origin: CGPoint) throws {
        let e = CGConfigureDisplayOrigin(config, display, Int32(origin.x.rounded()), Int32(origin.y.rounded()))
        guard e == .success else { throw DisplayBackendError(step: "move a screen", code: e.rawValue) }
    }

    public func complete() throws {
        defer { config = nil }
        let e = CGCompleteDisplayConfiguration(config, .forSession)
        guard e == .success else { throw DisplayBackendError(step: "apply the arrangement", code: e.rawValue) }
    }

    public func cancel() {
        if let c = config { CGCancelDisplayConfiguration(c) }
        config = nil
    }

    public func snapshot() -> DisplaySnapshot {
        var s = DisplaySnapshot()
        for d in DisplayEnumeration.onlineDisplayIDs() {
            s.origins[d] = CGDisplayBounds(d).origin
            let m = CGDisplayMirrorsDisplay(d)
            if m != kCGNullDirectDisplay { s.mirrors[d] = m }
        }
        return s
    }
}

public enum DisplayEnumeration {
    public static func onlineDisplayIDs() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    /// All online endpoints (including mirrored ones, which NSScreen hides).
    public static func endpoints() -> [Endpoint] {
        onlineDisplayIDs().map { d in
            var uuidString = ""
            if let u = CGDisplayCreateUUIDFromDisplayID(d)?.takeRetainedValue() {
                uuidString = (CFUUIDCreateString(nil, u) as String?) ?? ""
            }
            let id = EndpointIdentity(uuid: uuidString, vendorId: CGDisplayVendorNumber(d),
                                      productId: CGDisplayModelNumber(d), serial: CGDisplaySerialNumber(d))
            let m = CGDisplayMirrorsDisplay(d)
            return Endpoint(displayId: d, identity: id, name: DisplayNames.name(for: d), isBuiltin: CGDisplayIsBuiltin(d) != 0,
                            bounds: CGDisplayBounds(d), mirrorOf: m == kCGNullDirectDisplay ? nil : m)
        }
    }
}

import AppKit

public enum DisplayNames {
    public static func name(for d: CGDirectDisplayID) -> String {
        for s in NSScreen.screens {
            if let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber, n.uint32Value == d {
                return s.localizedName
            }
        }
        return CGDisplayIsBuiltin(d) != 0 ? "Built-in Display" : "Display \(d)"
    }
}
