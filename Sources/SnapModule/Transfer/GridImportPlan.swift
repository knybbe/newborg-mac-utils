import Foundation
import NewborgCore

/// What putting a grid on a connected screen will do, before anything is saved.
/// Built by `GridImportPlan.make` with the cross-platform algorithm of docs/snap-grid-format.md.
public struct GridImportPlan: Identifiable, Equatable, Sendable {
    /// The new layout: fresh id, the target's key, `usableRect` = the target's usable rect.
    public var layout: ZoneLayout
    /// True when the zones were scaled to the target's usable area (they did not fit exactly).
    public var adjusted: Bool
    /// The target's current active layout, which this plan replaces as active (nil = none yet).
    public var replaces: ZoneLayout?
    /// Where the grid came from (screen name, "Unknown display" or "Saved screen").
    public var sourceName: String
    public var sourcePlatform: String?
    public var targetName: String

    public var id: UUID { layout.id }
    public var pixelSizeLabel: String { layout.displayKey.pixelSizeLabel }

    public init(layout: ZoneLayout, adjusted: Bool, replaces: ZoneLayout?, sourceName: String,
                sourcePlatform: String? = nil, targetName: String) {
        self.layout = layout
        self.adjusted = adjusted
        self.replaces = replaces
        self.sourceName = sourceName
        self.sourcePlatform = sourcePlatform
        self.targetName = targetName
    }

    /// `roundHalfUp(a / b)` for b > 0 with integer math: `(2a + b) / (2b)` rounded toward −∞
    /// (identical to the spec formula for a >= 0).
    public static func roundHalfUp(_ a: Int64, _ b: Int64) -> Int64 {
        precondition(b > 0)
        let n = 2 * a + b, d = 2 * b
        let q = n / d
        return (n % d != 0 && n < 0) ? q - 1 : q
    }

    /// Maps one edge coordinate from source span (origin `s0`, length `sLen`) to target span.
    static func mapEdge(_ v: Int, from s0: Int, _ sLen: Int, to t0: Int, _ tLen: Int) -> Int {
        let scaled = roundHalfUp(Int64(v - s0) * Int64(tLen), Int64(sLen))
        return t0 + Int(scaled)
    }

    /// True when copying `zones` unchanged from usable `s` into usable `t` would leave a gap (or
    /// keep an overhang): some zone is flush with a side of `s`, and that side of `t` is elsewhere.
    /// Example: a grid that fills a Windows desktop above a 48 px taskbar, pasted on a screen whose
    /// usable area reaches the bottom, must grow to the new bottom instead of stopping 48 px short.
    static func flushEdgesMove(_ zones: [Zone], from s: PixelRect, to t: PixelRect) -> Bool {
        (s.minX != t.minX && zones.contains { $0.rect.minX == s.minX })
            || (s.maxX != t.maxX && zones.contains { $0.rect.maxX == s.maxX })
            || (s.minY != t.minY && zones.contains { $0.rect.minY == s.minY })
            || (s.maxY != t.maxY && zones.contains { $0.rect.maxY == s.maxY })
    }

    /// Maps every zone edge from usable `s` to usable `t` with `mapEdge` (shared edges stay shared,
    /// sides of `s` land exactly on sides of `t`). Throws `.tooSmall` if a zone would vanish.
    static func scaleZones(_ zones: [Zone], from s: PixelRect, to t: PixelRect) throws -> [Zone] {
        guard s.isPositive, t.isPositive else { throw SnapGridError.tooSmall }
        var placed: [Zone] = []
        placed.reserveCapacity(zones.count)
        for z in zones {
            let x0 = mapEdge(z.rect.minX, from: s.x, s.width, to: t.x, t.width)
            let x1 = mapEdge(z.rect.maxX, from: s.x, s.width, to: t.x, t.width)
            let y0 = mapEdge(z.rect.minY, from: s.y, s.height, to: t.y, t.height)
            let y1 = mapEdge(z.rect.maxY, from: s.y, s.height, to: t.y, t.height)
            guard x1 - x0 >= 1, y1 - y0 >= 1 else { throw SnapGridError.tooSmall }
            placed.append(Zone(id: z.id, rect: PixelRect(minX: x0, minY: y0, maxX: x1, maxY: y1)))
        }
        return placed
    }

    /// Places `zones` (saved against `sourceUsable` on a `sourcePixelWidth` × `sourcePixelHeight`
    /// screen) onto a target screen. Refuses a different pixel size with the spec sentence.
    /// 1. All zones fit the target usable rect and no zone is flush with a usable side that moves
    ///    → exact copy. 2. Else proportional edge scaling (the grid tiles the target exactly like
    ///    the source: no overlap, no new gap).
    public static func make(name: String, zones: [Zone], sourceUsable s: PixelRect,
                            sourcePixelWidth: Int, sourcePixelHeight: Int,
                            sourceName: String, sourcePlatform: String? = nil,
                            targetKey: DisplayLayoutKey, targetName: String, targetUsable t: PixelRect,
                            current: ZoneLayout?) throws -> GridImportPlan {
        guard sourcePixelWidth == targetKey.pixelWidth, sourcePixelHeight == targetKey.pixelHeight else {
            throw SnapGridError.pixelSizeMismatch(DisplayLayoutKey.pixelSizeMismatchMessage(
                sourceWidth: sourcePixelWidth, sourceHeight: sourcePixelHeight, targetName: targetName,
                targetWidth: targetKey.pixelWidth, targetHeight: targetKey.pixelHeight))
        }
        guard t.isPositive else { throw SnapGridError.doesNotFit(.outOfBounds(zones.first?.id ?? "")) }
        let placed: [Zone]
        let adjusted: Bool
        if zones.allSatisfy({ t.contains($0.rect) }) && !flushEdgesMove(zones, from: s, to: t) {
            placed = zones
            adjusted = false
        } else {
            placed = try scaleZones(zones, from: s, to: t)
            adjusted = true
        }
        let layout = ZoneLayout(id: UUID(), name: name, displayKey: targetKey, usableRect: t, zones: placed)
        do { try layout.validate(minZoneSize: 1) } catch let e as LayoutValidationError {
            throw SnapGridError.doesNotFit(e)
        }
        return GridImportPlan(layout: layout, adjusted: adjusted, replaces: current, sourceName: sourceName,
                              sourcePlatform: sourcePlatform, targetName: targetName)
    }

    /// Plan for a clipboard grid.
    public static func make(grid: SnapGridTransfer, targetKey: DisplayLayoutKey, targetName: String,
                            targetUsable: PixelRect, current: ZoneLayout?) throws -> GridImportPlan {
        try make(name: grid.layout.name, zones: grid.layout.zones, sourceUsable: grid.layout.usableRect,
                 sourcePixelWidth: grid.display.pixelWidth, sourcePixelHeight: grid.display.pixelHeight,
                 sourceName: grid.sourceName, sourcePlatform: grid.platform,
                 targetKey: targetKey, targetName: targetName, targetUsable: targetUsable, current: current)
    }

    /// Plan for a saved layout (connected or inactive screen) copied to another screen.
    public static func make(layout src: ZoneLayout, sourceName: String, targetKey: DisplayLayoutKey,
                            targetName: String, targetUsable: PixelRect, current: ZoneLayout?) throws -> GridImportPlan {
        try make(name: src.name, zones: src.zones, sourceUsable: src.usableRect,
                 sourcePixelWidth: src.displayKey.pixelWidth, sourcePixelHeight: src.displayKey.pixelHeight,
                 sourceName: sourceName, targetKey: targetKey, targetName: targetName,
                 targetUsable: targetUsable, current: current)
    }
}

/// In-memory, one-shot undo for an applied grid: re-assign the previous layout (or none) and
/// remove the layout that was added.
public struct GridUndo: Equatable, Sendable {
    public var key: DisplayLayoutKey
    public var addedLayoutId: UUID
    public var previousLayoutId: UUID?
    public var targetName: String
    public var layoutName: String

    public init(key: DisplayLayoutKey, addedLayoutId: UUID, previousLayoutId: UUID?, targetName: String, layoutName: String) {
        self.key = key
        self.addedLayoutId = addedLayoutId
        self.previousLayoutId = previousLayoutId
        self.targetName = targetName
        self.layoutName = layoutName
    }
}

extension LayoutLibrary {
    /// Adds the plan's layout and makes it the target's active layout. Returns how to undo it.
    @discardableResult
    public mutating func apply(_ plan: GridImportPlan) throws -> GridUndo {
        let key = plan.layout.displayKey
        let previous = activeLayout(for: key)?.id
        var next = self
        next.upsert(plan.layout)
        try next.assign(plan.layout.id, to: key)
        try next.document.validate()
        self = next
        return GridUndo(key: key, addedLayoutId: plan.layout.id, previousLayoutId: previous,
                        targetName: plan.targetName, layoutName: plan.layout.name)
    }

    /// Restores the state before `apply`: removes the added layout and re-assigns the previous one
    /// when it still exists (otherwise the screen is left without an active layout).
    public mutating func undo(_ u: GridUndo) {
        remove(u.addedLayoutId)
        document.assignments.removeAll { $0.displayKey == u.key }
        if let prev = u.previousLayoutId, document.layouts.contains(where: { $0.id == prev }) {
            document.assignments.append(LayoutAssignment(displayKey: u.key, layoutId: prev))
        }
    }
}
