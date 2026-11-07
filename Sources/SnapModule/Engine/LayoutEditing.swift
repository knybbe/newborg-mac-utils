import NewborgCore

public enum ZoneEdge: CaseIterable, Sendable {
    case left, right, top, bottom

    public var opposite: ZoneEdge {
        switch self { case .left: return .right; case .right: return .left; case .top: return .bottom; case .bottom: return .top }
    }
    public var axis: Axis { (self == .left || self == .right) ? .horizontal : .vertical }

    func value(of r: PixelRect) -> Int {
        switch self { case .left: return r.minX; case .right: return r.maxX; case .top: return r.minY; case .bottom: return r.maxY }
    }

    func setting(_ v: Int, on r: PixelRect) -> PixelRect {
        switch self {
        case .left: return PixelRect(minX: v, minY: r.minY, maxX: r.maxX, maxY: r.maxY)
        case .right: return PixelRect(minX: r.minX, minY: r.minY, maxX: v, maxY: r.maxY)
        case .top: return PixelRect(minX: r.minX, minY: v, maxX: r.maxX, maxY: r.maxY)
        case .bottom: return PixelRect(minX: r.minX, minY: r.minY, maxX: r.maxX, maxY: v)
        }
    }
}

public enum LayoutEditError: Error, Equatable, Sendable {
    case unknownZone
    case notRectangular
    case notAGrid
    case linkedNeighborConflict
    case tooSmall
    case outOfBounds
    case overlap
    case needsTwoZones

    public var message: String {
        switch self {
        case .unknownZone: return "That zone no longer exists."
        case .notRectangular: return "Only zones that together form a rectangle can be merged."
        case .notAGrid: return "Select zones that line up in rows or columns."
        case .linkedNeighborConflict: return "A neighbouring zone would become too small or overlap."
        case .tooSmall: return "Zones can’t be smaller than the minimum size."
        case .outOfBounds: return "Zones must stay inside the usable desktop."
        case .overlap: return "Zones can’t overlap."
        case .needsTwoZones: return "Select at least two zones."
        }
    }
}

/// The single pure geometry engine shared by the editor, the drag preview and the final snap.
/// All operations return a new layout or throw; they never partially apply.
public struct LayoutEditor: Sendable {
    public var minSize: Int

    public init(minSize: Int) { self.minSize = minSize }

    private func perpendicularOverlap(_ a: PixelRect, _ b: PixelRect, axis: Axis) -> Bool {
        axis == .horizontal ? (a.minY < b.maxY && b.minY < a.maxY) : (a.minX < b.maxX && b.minX < a.maxX)
    }

    // MARK: Edges

    /// The set of (zone, edge) pairs that form one linked divider with the given edge.
    func linkedEdges(_ edge: ZoneEdge, of id: String, in layout: ZoneLayout) -> [(String, ZoneEdge)] {
        guard let start = layout.zone(id) else { return [] }
        let coord = edge.value(of: start.rect)
        var result: [(String, ZoneEdge)] = [(id, edge)]
        var seen: Set<String> = ["\(id)|\(edge)"]
        var queue = [(start, edge)]
        while let (z, e) = queue.popLast() {
            for other in layout.zones where other.id != z.id {
                let oe = e.opposite
                guard oe.value(of: other.rect) == coord, perpendicularOverlap(z.rect, other.rect, axis: e.axis) else { continue }
                let k = "\(other.id)|\(oe)"
                if seen.insert(k).inserted { result.append((other.id, oe)); queue.append((other, oe)) }
            }
        }
        return result
    }

    public func moveEdge(_ edge: ZoneEdge, of id: String, to value: Int, in layout: ZoneLayout) throws -> ZoneLayout {
        guard layout.zone(id) != nil else { throw LayoutEditError.unknownZone }
        var out = layout
        for (zid, e) in linkedEdges(edge, of: id, in: layout) {
            let i = out.zones.firstIndex { $0.id == zid }!
            out.zones[i].rect = e.setting(value, on: out.zones[i].rect)
        }
        try check(out)
        return out
    }

    // MARK: Split / merge / delete / set

    public func split(_ id: String, vertically: Bool, in layout: ZoneLayout) throws -> ZoneLayout {
        guard let i = layout.zones.firstIndex(where: { $0.id == id }) else { throw LayoutEditError.unknownZone }
        let r = layout.zones[i].rect
        let a: PixelRect, b: PixelRect
        if vertically {
            let w1 = (r.width + 1) / 2
            a = PixelRect(x: r.x, y: r.y, width: w1, height: r.height)
            b = PixelRect(x: r.x + w1, y: r.y, width: r.width - w1, height: r.height)
        } else {
            let h1 = (r.height + 1) / 2
            a = PixelRect(x: r.x, y: r.y, width: r.width, height: h1)
            b = PixelRect(x: r.x, y: r.y + h1, width: r.width, height: r.height - h1)
        }
        var out = layout
        out.zones[i].rect = a
        out.zones.insert(Zone(id: layout.nextZoneId(), rect: b), at: i + 1)
        try check(out)
        return out
    }

    public func merge(_ ids: [String], in layout: ZoneLayout) throws -> ZoneLayout {
        let picked = layout.zones.filter { ids.contains($0.id) }
        guard picked.count >= 2 else { throw LayoutEditError.needsTwoZones }
        guard let union = ZoneSelector.rectangularUnion(picked) else { throw LayoutEditError.notRectangular }
        let keep = picked.map(\.id).min()!
        var out = layout
        out.zones = layout.zones.compactMap { z in
            if z.id == keep { return Zone(id: keep, rect: union) }
            return ids.contains(z.id) ? nil : z
        }
        try check(out)
        return out
    }

    public func delete(_ ids: [String], in layout: ZoneLayout) -> ZoneLayout {
        var out = layout
        out.zones.removeAll { ids.contains($0.id) }
        return out
    }

    public func setRect(_ rect: PixelRect, for id: String, in layout: ZoneLayout) throws -> ZoneLayout {
        guard let i = layout.zones.firstIndex(where: { $0.id == id }) else { throw LayoutEditError.unknownZone }
        var out = layout
        out.zones[i].rect = rect
        try check(out)
        return out
    }

    public func add(_ rect: PixelRect, in layout: ZoneLayout) throws -> ZoneLayout {
        var out = layout
        out.zones.append(Zone(id: layout.nextZoneId(), rect: rect))
        try check(out)
        return out
    }

    // MARK: Equal sizes

    /// Makes the selected zones' columns (horizontal) or rows (vertical) equal within the selection's
    /// outer span. Remainder pixels go to the first columns/rows, so sizes differ by at most one pixel.
    /// Unselected zones that share a moved divider with the selection move with it.
    public func equalize(_ ids: [String], axis: Axis, in layout: ZoneLayout) throws -> ZoneLayout {
        let selected = layout.zones.filter { ids.contains($0.id) }
        guard selected.count >= 2 else { throw LayoutEditError.needsTwoZones }
        let lo: ZoneEdge = axis == .horizontal ? .left : .top
        let hi: ZoneEdge = lo.opposite

        let edges = Array(Set(selected.flatMap { [lo.value(of: $0.rect), hi.value(of: $0.rect)] })).sorted()
        let n = edges.count - 1
        guard n >= 1 else { return layout }
        // Every zone must occupy exactly one interval, and every interval must be occupied.
        var covered = Set<Int>()
        for z in selected {
            guard let k = edges.firstIndex(of: lo.value(of: z.rect)), edges[k + 1] == hi.value(of: z.rect) else {
                throw LayoutEditError.notAGrid
            }
            covered.insert(k)
        }
        guard covered.count == n else { throw LayoutEditError.notAGrid }
        if n == 1 { return layout }

        let total = edges[n] - edges[0]
        let base = total / n, rem = total % n
        var mapped: [Int: Int] = [:]
        var pos = edges[0]
        for k in 0...n {
            mapped[edges[k]] = pos
            if k < n { pos += base + (k < rem ? 1 : 0) }
        }

        // Moving pairs: every selected edge, then any unselected zone linked to a moving divider.
        var moving: [String: Set<ZoneEdge>] = [:]
        for z in selected { moving[z.id] = [lo, hi] }
        var linked = Set<String>()
        var changed = true
        while changed {
            changed = false
            for z in layout.zones {
                for e in [lo, hi] where !(moving[z.id]?.contains(e) ?? false) {
                    let v = e.value(of: z.rect)
                    guard let nv = mapped[v], nv != v else { continue }
                    let touches = layout.zones.contains { m in
                        (moving[m.id]?.contains(e.opposite) ?? false) && e.opposite.value(of: m.rect) == v &&
                        perpendicularOverlap(m.rect, z.rect, axis: axis)
                    }
                    if touches {
                        moving[z.id, default: []].insert(e)
                        if !ids.contains(z.id) { linked.insert(z.id) }
                        changed = true
                    }
                }
            }
        }

        var out = layout
        for i in out.zones.indices {
            guard let es = moving[out.zones[i].id] else { continue }
            var r = out.zones[i].rect
            for e in es { r = e.setting(mapped[e.value(of: layout.zones[i].rect)]!, on: r) }
            out.zones[i].rect = r
        }
        do { try check(out) } catch {
            throw linked.isEmpty ? error : LayoutEditError.linkedNeighborConflict
        }
        return out
    }

    // MARK: Validation

    public func check(_ layout: ZoneLayout) throws {
        for z in layout.zones {
            if z.rect.width < minSize || z.rect.height < minSize { throw LayoutEditError.tooSmall }
            if !layout.usableRect.contains(z.rect) { throw LayoutEditError.outOfBounds }
        }
        for i in layout.zones.indices {
            for j in layout.zones.indices where j > i && layout.zones[i].rect.intersects(layout.zones[j].rect) {
                throw LayoutEditError.overlap
            }
        }
    }
}
