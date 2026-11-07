import NewborgCore

/// The zones a drag would snap into and the exact rectangle the window would receive.
public struct ZoneSelection: Equatable, Sendable {
    public var zoneIds: [String]
    public var rect: PixelRect
    public init(zoneIds: [String], rect: PixelRect) { self.zoneIds = zoneIds; self.rect = rect }
}

/// Picks zones under the pointer. Inside a zone it selects that zone; within `band` pixels of
/// where zones meet it selects all touching zones (two at an edge, four at a junction) as long as
/// their union is an exact rectangle. `hysteresis` keeps a previous selection a little longer to
/// avoid flicker. Ties resolve by zone id.
public struct ZoneSelector: Sendable {
    public var band: Int
    public var hysteresis: Int
    public private(set) var previous: ZoneSelection?

    public init(band: Int, hysteresis: Int) {
        self.band = band
        self.hysteresis = hysteresis
    }

    public mutating func reset() { previous = nil }

    public mutating func select(at p: PixelPoint, in zones: [Zone]) -> ZoneSelection? {
        guard let hovered = Self.hoveredZone(at: p, in: zones) else { previous = nil; return nil }
        let prevIds = Set(previous?.zoneIds ?? [])
        let candidates = zones
            .filter { z in
                let reach = band + (prevIds.contains(z.id) ? hysteresis : 0)
                return z.id == hovered.id || z.rect.insetBy(reach).contains(p)
            }
            .sorted { $0.id < $1.id }

        let result: ZoneSelection
        if candidates.count > 1, let union = Self.rectangularUnion(candidates) {
            result = ZoneSelection(zoneIds: candidates.map(\.id), rect: union)
        } else {
            result = ZoneSelection(zoneIds: [hovered.id], rect: hovered.rect)
        }
        previous = result
        return result
    }

    /// The zone containing the point, or the nearest one when the point is in a gap.
    public static func hoveredZone(at p: PixelPoint, in zones: [Zone]) -> Zone? {
        if let inside = zones.filter({ $0.rect.contains(p) }).min(by: { $0.id < $1.id }) { return inside }
        return zones.min { a, b in
            let da = a.rect.distanceSquared(to: p), db = b.rect.distanceSquared(to: p)
            return da == db ? a.id < b.id : da < db
        }
    }

    /// The bounding rectangle when the zones tile it exactly (no holes, no overlaps), else nil.
    public static func rectangularUnion(_ zones: [Zone]) -> PixelRect? {
        guard let first = zones.first else { return nil }
        let bounds = zones.dropFirst().reduce(first.rect) { $0.union($1.rect) }
        let area = zones.reduce(0) { $0 + $1.rect.area }
        guard area == bounds.area else { return nil }
        for i in zones.indices {
            for j in zones.indices where j > i && zones[i].rect.intersects(zones[j].rect) { return nil }
        }
        return bounds
    }
}
