import CoreGraphics
import Foundation

/// The four Zenbook Duo arrangements Newborg can restore.
public enum Arrangement: String, Codable, CaseIterable, Sendable, Identifiable {
    case left, right, tent, topStrip
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .left: return "Left"
        case .right: return "Right"
        case .tent: return "Tent"
        case .topStrip: return "Top Strip"
        }
    }

    public var subtitle: String {
        switch self {
        case .left: return "Both Duo screens stacked left of the MacBook"
        case .right: return "Both Duo screens stacked right of the MacBook"
        case .tent: return "Both Duo screens show the same picture"
        case .topStrip: return "Only the upper screen, above the MacBook"
        }
    }

    public var symbol: String {
        switch self {
        case .left: return "rectangle.lefthalf.inset.filled"
        case .right: return "rectangle.righthalf.inset.filled"
        case .tent: return "rectangle.on.rectangle"
        case .topStrip: return "rectangle.tophalf.inset.filled"
        }
    }
}

/// Stable identity of one display endpoint as far as public CG information allows.
public struct EndpointIdentity: Codable, Hashable, Sendable {
    public var uuid: String
    public var vendorId: UInt32
    public var productId: UInt32
    public var serial: UInt32

    public init(uuid: String, vendorId: UInt32, productId: UInt32, serial: UInt32) {
        self.uuid = uuid; self.vendorId = vendorId; self.productId = productId; self.serial = serial
    }

    public func matches(_ o: EndpointIdentity) -> Bool {
        if !uuid.isEmpty && uuid == o.uuid { return true }
        return serial != 0 && vendorId == o.vendorId && productId == o.productId && serial == o.serial
    }

    var canonical: String { serial != 0 ? "\(vendorId)-\(productId)-\(serial)" : uuid }
}

/// One online display as seen right now. `displayId` is valid for this session only.
public struct Endpoint: Equatable, Sendable {
    public var displayId: CGDirectDisplayID
    public var identity: EndpointIdentity
    public var name: String
    public var isBuiltin: Bool
    /// Global logical bounds, top-left origin (CGDisplayBounds).
    public var bounds: CGRect
    public var mirrorOf: CGDirectDisplayID?

    public init(displayId: CGDirectDisplayID, identity: EndpointIdentity, name: String, isBuiltin: Bool,
                bounds: CGRect, mirrorOf: CGDirectDisplayID? = nil) {
        self.displayId = displayId; self.identity = identity; self.name = name
        self.isBuiltin = isBuiltin; self.bounds = bounds; self.mirrorOf = mirrorOf
    }
}

public struct DuoEnrollment: Codable, Equatable, Sendable {
    public var upper: EndpointIdentity
    public var lower: EndpointIdentity
    public init(upper: EndpointIdentity, lower: EndpointIdentity) { self.upper = upper; self.lower = lower }
}

/// What the Mac can currently see of the enrolled Duo.
public enum DuoConnection: Equatable, Sendable {
    case notEnrolled
    case absent
    case upperOnly(upper: Endpoint)
    case lowerOnly(lower: Endpoint)
    case both(upper: Endpoint, lower: Endpoint)
    /// Identities collide or repeat — never guess which screen is which.
    case ambiguous

    public static func resolve(_ endpoints: [Endpoint], enrollment: DuoEnrollment?) -> DuoConnection {
        guard let e = enrollment else { return .notEnrolled }
        if e.upper.matches(e.lower) { return .ambiguous }
        let externals = endpoints.filter { !$0.isBuiltin }
        let uppers = externals.filter { $0.identity.matches(e.upper) }
        let lowers = externals.filter { $0.identity.matches(e.lower) }
        if uppers.count > 1 || lowers.count > 1 { return .ambiguous }
        if let u = uppers.first, let l = lowers.first, u.displayId == l.displayId { return .ambiguous }
        switch (uppers.first, lowers.first) {
        case let (u?, l?): return .both(upper: u, lower: l)
        case let (u?, nil): return .upperOnly(upper: u)
        case let (nil, l?): return .lowerOnly(lower: l)
        default: return .absent
        }
    }
}

/// Canonical, order-independent description of which enrolled endpoints are connected.
public struct CombinationKey: Hashable, Codable, Sendable, CustomStringConvertible {
    public var value: String
    public init(endpoints: [Endpoint]) {
        let builtin = endpoints.contains { $0.isBuiltin } ? "builtin" : "clamshell"
        let ids = endpoints.filter { !$0.isBuiltin }.map(\.identity.canonical).sorted()
        value = ([builtin] + ids).joined(separator: "+")
    }
    public var description: String { value }
}

/// `display-profiles.json`.
public struct DisplayProfiles: Codable, Equatable, Sendable {
    public var schemaVersion: Int = 1
    public var enrollment: DuoEnrollment?
    /// Last arrangement Kim confirmed for each connected combination. Remembered, not detected.
    public var lastConfirmed: [String: Arrangement] = [:]
    /// Horizontal offset of the top strip from centred, in logical points.
    public var topStripOffset: Int = 0
    public var autoRestore: Bool = false

    public init() {}
}
