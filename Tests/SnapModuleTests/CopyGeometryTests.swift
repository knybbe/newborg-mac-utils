import CoreGraphics
import XCTest
import NewborgCore
@testable import SnapModule

/// Shared assertions for copied grids: they must tile their usable area exactly like the source.
enum CopyGeometryChecks {
    /// No two zones overlap, every zone is inside `area`, and together they cover all of it.
    static func assertTiles(_ zones: [Zone], _ area: PixelRect, file: StaticString = #filePath, line: UInt = #line) {
        for i in zones.indices {
            XCTAssertTrue(area.contains(zones[i].rect), "\(zones[i].id) \(zones[i].rect) outside \(area)", file: file, line: line)
            for j in zones.indices where j > i {
                XCTAssertFalse(zones[i].rect.intersects(zones[j].rect), "\(zones[i].id) overlaps \(zones[j].id)", file: file, line: line)
            }
        }
        XCTAssertEqual(zones.reduce(0) { $0 + $1.rect.area }, area.area, "zones leave a gap in \(area)", file: file, line: line)
    }

    /// Every edge two source zones share is shared in the copy, and every zone flush with a side of
    /// the source usable area is flush with the same side of the target usable area.
    static func assertEdgesLineUp(source: [Zone], _ s: PixelRect, copy: [Zone], _ t: PixelRect,
                                  file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(source.map(\.id), copy.map(\.id), file: file, line: line)
        for (a, b) in zip(source, copy) {
            if a.rect.minX == s.minX { XCTAssertEqual(b.rect.minX, t.minX, file: file, line: line) }
            if a.rect.maxX == s.maxX { XCTAssertEqual(b.rect.maxX, t.maxX, file: file, line: line) }
            if a.rect.minY == s.minY { XCTAssertEqual(b.rect.minY, t.minY, file: file, line: line) }
            if a.rect.maxY == s.maxY { XCTAssertEqual(b.rect.maxY, t.maxY, file: file, line: line) }
        }
        for i in source.indices {
            for j in source.indices where j != i {
                let (a, b) = (source[i].rect, source[j].rect)
                let (ca, cb) = (copy[i].rect, copy[j].rect)
                if a.maxX == b.minX { XCTAssertEqual(ca.maxX, cb.minX, "\(source[i].id)|\(source[j].id) x", file: file, line: line) }
                if a.maxY == b.minY { XCTAssertEqual(ca.maxY, cb.minY, "\(source[i].id)|\(source[j].id) y", file: file, line: line) }
                if a.minX == b.minX { XCTAssertEqual(ca.minX, cb.minX, file: file, line: line) }
                if a.minY == b.minY { XCTAssertEqual(ca.minY, cb.minY, file: file, line: line) }
            }
        }
    }

    /// A random guillotine tiling of `area` with `count` zones, each at least `minSize` px.
    static func randomTiling(_ area: PixelRect, count: Int, minSize: Int, rng: inout SeededRNG) -> [Zone] {
        var rects = [area]
        var attempts = 0
        while rects.count < count && attempts < count * 20 {
            attempts += 1
            let i = rng.nextInt(upperBound: rects.count)
            let r = rects[i]
            let vertical = rng.nextBool()
            let span = vertical ? r.width : r.height
            guard span >= 2 * minSize else { continue }
            let cut = minSize + rng.nextInt(upperBound: span - 2 * minSize + 1)
            if vertical {
                rects[i] = PixelRect(x: r.x, y: r.y, width: cut, height: r.height)
                rects.append(PixelRect(x: r.x + cut, y: r.y, width: r.width - cut, height: r.height))
            } else {
                rects[i] = PixelRect(x: r.x, y: r.y, width: r.width, height: cut)
                rects.append(PixelRect(x: r.x, y: r.y + cut, width: r.width, height: r.height - cut))
            }
        }
        return rects.enumerated().map { Zone(id: "zone-\($0.offset + 1)", rect: $0.element) }
    }
}

/// Screens of different resolution, aspect, scale and orientation (pixel size, points, usable areas).
private struct TestScreen {
    var name: String
    var pixelWidth: Int
    var pixelHeight: Int
    var pointWidth: CGFloat
    var pointHeight: CGFloat

    var key: DisplayLayoutKey {
        DisplayLayoutKey(vendorId: 1, productId: 2, pixelWidth: pixelWidth, pixelHeight: pixelHeight,
                         logicalWidth: Int(pointWidth), logicalHeight: Int(pointHeight), rotationDegrees: 0)
    }

    var full: PixelRect { PixelRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight) }

    /// Usable areas seen in practice: full, Mac menu bar (+ Dock bottom/left/right), Windows
    /// taskbar bottom/top/left.
    var usableAreas: [PixelRect] {
        let menu = max(1, pixelHeight / 43), dock = max(1, pixelHeight / 14), bar = max(1, pixelHeight / 45)
        return [
            full,
            PixelRect(x: 0, y: menu, width: pixelWidth, height: pixelHeight - menu),
            PixelRect(x: 0, y: menu, width: pixelWidth, height: pixelHeight - menu - dock),
            PixelRect(x: dock, y: menu, width: pixelWidth - dock, height: pixelHeight - menu),
            PixelRect(x: 0, y: menu, width: pixelWidth - dock, height: pixelHeight - menu),
            PixelRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight - bar),
            PixelRect(x: 0, y: bar, width: pixelWidth, height: pixelHeight - bar),
            PixelRect(x: bar * 2, y: 0, width: pixelWidth - bar * 2, height: pixelHeight),
        ]
    }

    func geometry(usable: PixelRect, origin: CGPoint = .zero) -> DisplayGeometry {
        let sx = pointWidth / CGFloat(pixelWidth), sy = pointHeight / CGFloat(pixelHeight)
        let frame = CGRect(origin: origin, size: CGSize(width: pointWidth, height: pointHeight))
        let u = CGRect(x: origin.x + CGFloat(usable.x) * sx, y: origin.y + CGFloat(usable.y) * sy,
                       width: CGFloat(usable.width) * sx, height: CGFloat(usable.height) * sy)
        return DisplayGeometry(pixelWidth: pixelWidth, pixelHeight: pixelHeight, logicalFrame: frame, usableLogicalFrame: u)
    }
}

private let screens: [TestScreen] = [
    TestScreen(name: "4K at 2x", pixelWidth: 3840, pixelHeight: 2160, pointWidth: 1920, pointHeight: 1080),
    TestScreen(name: "4K looks like 2560", pixelWidth: 3840, pixelHeight: 2160, pointWidth: 2560, pointHeight: 1440),
    TestScreen(name: "4K at 1x", pixelWidth: 3840, pixelHeight: 2160, pointWidth: 3840, pointHeight: 2160),
    TestScreen(name: "QHD", pixelWidth: 2560, pixelHeight: 1440, pointWidth: 2560, pointHeight: 1440),
    TestScreen(name: "MacBook Pro 14", pixelWidth: 3024, pixelHeight: 1964, pointWidth: 1512, pointHeight: 982),
    TestScreen(name: "4K portrait", pixelWidth: 2160, pixelHeight: 3840, pointWidth: 1080, pointHeight: 1920),
    TestScreen(name: "FHD portrait", pixelWidth: 1080, pixelHeight: 1920, pointWidth: 1080, pointHeight: 1920),
    TestScreen(name: "Ultrawide", pixelWidth: 3440, pixelHeight: 1440, pointWidth: 3440, pointHeight: 1440),
    TestScreen(name: "5K", pixelWidth: 5120, pixelHeight: 2880, pointWidth: 2560, pointHeight: 1440),
    TestScreen(name: "Laptop 1366", pixelWidth: 1366, pixelHeight: 768, pointWidth: 1366, pointHeight: 768),
    TestScreen(name: "16:10 at 1.25", pixelWidth: 2560, pixelHeight: 1600, pointWidth: 2048, pointHeight: 1280),
]

@MainActor
final class CopyGeometryTests: XCTestCase {
    /// Copy / paste between every pair of screens with the same pixel size (the only copies the app
    /// offers), across all usable-area shapes: the copy tiles the target exactly like the source.
    func testSamePixelSizeCopiesTileTheTargetExactly() throws {
        var rng = SeededRNG(seed: 0x0116)
        for src in screens {
            for dst in screens where dst.pixelWidth == src.pixelWidth && dst.pixelHeight == src.pixelHeight {
                for s in src.usableAreas {
                    let zones = CopyGeometryChecks.randomTiling(s, count: 1 + rng.nextInt(upperBound: 9), minSize: 64, rng: &rng)
                    let layout = ZoneLayout(name: "Grid", displayKey: src.key, usableRect: s, zones: zones)
                    try layout.validate()
                    for t in dst.usableAreas {
                        let plan = try GridImportPlan.make(layout: layout, sourceName: src.name, targetKey: dst.key,
                                                           targetName: dst.name, targetUsable: t, current: nil)
                        CopyGeometryChecks.assertTiles(plan.layout.zones, t)
                        CopyGeometryChecks.assertEdgesLineUp(source: zones, s, copy: plan.layout.zones, t)
                        XCTAssertEqual(plan.adjusted, s != t, "\(src.name) \(s) → \(dst.name) \(t)")
                        assertWindowFramesLineUp(plan.layout.zones, on: dst.geometry(usable: t, origin: CGPoint(x: -dst.pointWidth, y: -40)))
                        // Through the clipboard JSON as well.
                        let grid = SnapGridTransfer(layout: layout, displayName: src.name, appVersion: "0.1.16")
                        let pasted = try GridImportPlan.make(grid: try SnapGridTransfer.decode(try grid.encodedString()),
                                                             targetKey: dst.key, targetName: dst.name, targetUsable: t, current: nil)
                        XCTAssertEqual(pasted.layout.zones, plan.layout.zones)
                    }
                }
            }
        }
    }

    /// The edge-mapping engine itself, between screens of different resolution, aspect and
    /// orientation (landscape ↔ portrait): no overlap, no gap, shared edges stay shared.
    func testEdgeScalingAcrossResolutionsAspectsAndOrientations() throws {
        var rng = SeededRNG(seed: 0xC0FFEE)
        for src in screens {
            let s = src.usableAreas[rng.nextInt(upperBound: src.usableAreas.count)]
            let zones = CopyGeometryChecks.randomTiling(s, count: 2 + rng.nextInt(upperBound: 8), minSize: 160, rng: &rng)
            for dst in screens {
                for t in dst.usableAreas {
                    let copy = try GridImportPlan.scaleZones(zones, from: s, to: t)
                    CopyGeometryChecks.assertTiles(copy, t)
                    CopyGeometryChecks.assertEdgesLineUp(source: zones, s, copy: copy, t)
                    assertWindowFramesLineUp(copy, on: dst.geometry(usable: t))
                }
            }
        }
    }

    func testDifferentPixelSizeIsStillRefused() throws {
        let src = screens[0], dst = screens[3]
        let layout = LayoutTemplate.threeColumns.makeLayout(name: "Three", key: src.key, usable: src.full)
        XCTAssertThrowsError(try GridImportPlan.make(layout: layout, sourceName: "A", targetKey: dst.key, targetName: "B",
                                                     targetUsable: dst.full, current: nil)) {
            guard case SnapGridError.pixelSizeMismatch = $0 else { return XCTFail("\($0)") }
        }
    }

    /// Zones → window frames in points (what Snap hands to Accessibility): neighbours still share
    /// their edge exactly and never overlap, on 1x, 1.25x, 1.5x, 2x and portrait screens.
    private func assertWindowFramesLineUp(_ zones: [Zone], on g: DisplayGeometry, file: StaticString = #filePath, line: UInt = #line) {
        let frames = zones.map { g.globalRect(for: $0.rect) }
        for i in zones.indices {
            XCTAssertTrue(g.usableLogicalFrame.insetBy(dx: -0.5, dy: -0.5).contains(frames[i]), "\(frames[i]) outside \(g.usableLogicalFrame)", file: file, line: line)
            for j in zones.indices where j != i {
                let (a, b) = (zones[i].rect, zones[j].rect)
                let inter = frames[i].intersection(frames[j])
                XCTAssertTrue(inter.isNull || inter.width == 0 || inter.height == 0, "frames overlap", file: file, line: line)
                if a.maxX == b.minX { XCTAssertEqual(frames[i].maxX, frames[j].minX, file: file, line: line) }
                if a.maxY == b.minY { XCTAssertEqual(frames[i].maxY, frames[j].minY, file: file, line: line) }
            }
        }
    }
}
