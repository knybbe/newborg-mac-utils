import NewborgCore

/// Magnetic snapping of a dragged edge to nearby candidate edges (zones or underlying windows).
public struct EdgeSnapper: Sendable {
    public var threshold: Int
    public init(threshold: Int) { self.threshold = threshold }

    public func snap(_ value: Int, to candidates: [Int]) -> Int {
        var best: Int?
        for c in candidates where abs(c - value) <= threshold {
            if let b = best {
                let dc = abs(c - value), db = abs(b - value)
                if dc < db || (dc == db && c < b) { best = c }
            } else {
                best = c
            }
        }
        return best ?? value
    }
}

/// Starter layouts, computed in exact integer pixels for the target usable rectangle.
public enum LayoutTemplate: String, CaseIterable, Sendable {
    case full, twoColumns, threeColumns, fourColumns, mainAndSide, twoRows, grid2x2, grid3x2

    public var title: String {
        switch self {
        case .full: return "Full"
        case .twoColumns: return "2 Columns"
        case .threeColumns: return "3 Columns"
        case .fourColumns: return "4 Columns"
        case .mainAndSide: return "Main + Side"
        case .twoRows: return "2 Rows"
        case .grid2x2: return "2 × 2 Grid"
        case .grid3x2: return "3 × 2 Grid"
        }
    }

    public var symbol: String {
        switch self {
        case .full: return "rectangle"
        case .twoColumns: return "rectangle.split.2x1"
        case .threeColumns: return "rectangle.split.3x1"
        case .fourColumns: return "square.split.4x1"
        case .mainAndSide: return "sidebar.right"
        case .twoRows: return "rectangle.split.1x2"
        case .grid2x2: return "rectangle.split.2x2"
        case .grid3x2: return "square.grid.3x2"
        }
    }

    static func splits(_ total: Int, _ n: Int) -> [Int] {
        (0..<n).map { total / n + ($0 < total % n ? 1 : 0) }
    }

    static func grid(_ u: PixelRect, cols: [Int], rows: [Int]) -> [Zone] {
        var zones: [Zone] = []
        var y = u.y
        for h in rows {
            var x = u.x
            for w in cols {
                zones.append(Zone(id: "zone-\(zones.count + 1)", rect: PixelRect(x: x, y: y, width: w, height: h)))
                x += w
            }
            y += h
        }
        return zones
    }

    public func makeLayout(name: String, key: DisplayLayoutKey, usable u: PixelRect) -> ZoneLayout {
        let zones: [Zone]
        switch self {
        case .full: zones = Self.grid(u, cols: [u.width], rows: [u.height])
        case .twoColumns: zones = Self.grid(u, cols: Self.splits(u.width, 2), rows: [u.height])
        case .threeColumns: zones = Self.grid(u, cols: Self.splits(u.width, 3), rows: [u.height])
        case .fourColumns: zones = Self.grid(u, cols: Self.splits(u.width, 4), rows: [u.height])
        case .mainAndSide:
            let main = u.width * 2 / 3
            zones = Self.grid(u, cols: [main, u.width - main], rows: [u.height])
        case .twoRows: zones = Self.grid(u, cols: [u.width], rows: Self.splits(u.height, 2))
        case .grid2x2: zones = Self.grid(u, cols: Self.splits(u.width, 2), rows: Self.splits(u.height, 2))
        case .grid3x2: zones = Self.grid(u, cols: Self.splits(u.width, 3), rows: Self.splits(u.height, 2))
        }
        return ZoneLayout(name: name, displayKey: key, usableRect: u, zones: zones)
    }
}
