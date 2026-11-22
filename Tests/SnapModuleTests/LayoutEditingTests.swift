import XCTest
import NewborgCore
@testable import SnapModule

@MainActor
final class LayoutEditingTests: XCTestCase {
    let editor = LayoutEditor(minSize: 64)
    let usable = PixelRect(x: 0, y: 0, width: 3840, height: 2160)

    func columns(_ widths: [Int], height: Int = 2160) -> ZoneLayout {
        var x = 0
        var zones: [Zone] = []
        for (i, w) in widths.enumerated() {
            zones.append(Zone(id: "c\(i)", rect: PixelRect(x: x, y: 0, width: w, height: height)))
            x += w
        }
        return ZoneLayout(name: "Cols", displayKey: key4K, usableRect: PixelRect(x: 0, y: 0, width: x, height: height), zones: zones)
    }

    func testMovingSharedDividerMovesBothSides() throws {
        let l = try editor.moveEdge(.right, of: "c0", to: 1500, in: columns([1920, 1920]))
        XCTAssertEqual(l.zone("c0")?.rect, PixelRect(x: 0, y: 0, width: 1500, height: 2160))
        XCTAssertEqual(l.zone("c1")?.rect, PixelRect(x: 1500, y: 0, width: 2340, height: 2160))
    }

    func testMovingOuterEdgeOutsideUsableThrows() {
        XCTAssertThrowsError(try editor.moveEdge(.right, of: "c1", to: 3900, in: columns([1920, 1920]))) {
            XCTAssertEqual($0 as? LayoutEditError, .outOfBounds)
        }
    }

    func testMovingDividerBelowMinimumThrows() {
        XCTAssertThrowsError(try editor.moveEdge(.right, of: "c0", to: 3800, in: columns([1920, 1920]))) {
            XCTAssertEqual($0 as? LayoutEditError, .tooSmall)
        }
    }

    func testEqualizeThreeColumns() throws {
        let l = try editor.equalize(["c0", "c1", "c2"], axis: .horizontal, in: columns([1000, 1500, 1340]))
        XCTAssertEqual(l.zones.map(\.rect.width), [1280, 1280, 1280])
        XCTAssertEqual(l.zones.map(\.rect.x), [0, 1280, 2560])
    }

    func testEqualizeDistributesRemainderLeftToRight() throws {
        let l = try editor.equalize(["c0", "c1", "c2"], axis: .horizontal, in: columns([300, 400, 301]))
        XCTAssertEqual(l.zones.map(\.rect.width), [334, 334, 333])
    }

    func testEqualizeHeights() throws {
        let rows = ZoneLayout(name: "Rows", displayKey: key4K, usableRect: usable, zones: [
            Zone(id: "top", rect: PixelRect(x: 0, y: 0, width: 3840, height: 500)),
            Zone(id: "bottom", rect: PixelRect(x: 0, y: 500, width: 3840, height: 1660)),
        ])
        let l = try editor.equalize(["top", "bottom"], axis: .vertical, in: rows)
        XCTAssertEqual(l.zones.map(\.rect.height), [1080, 1080])
    }

    /// a | b1/b2 — equalizing a and b1 must also move b2's left edge (linked divider).
    func splitRight() -> ZoneLayout {
        ZoneLayout(name: "Split", displayKey: key4K, usableRect: usable, zones: [
            Zone(id: "a", rect: PixelRect(x: 0, y: 0, width: 1000, height: 2160)),
            Zone(id: "b1", rect: PixelRect(x: 1000, y: 0, width: 2840, height: 1080)),
            Zone(id: "b2", rect: PixelRect(x: 1000, y: 1080, width: 2840, height: 1080)),
        ])
    }

    func testEqualizePropagatesLinkedNeighbour() throws {
        let l = try editor.equalize(["a", "b1"], axis: .horizontal, in: splitRight())
        XCTAssertEqual(l.zone("a")?.rect.width, 1920)
        XCTAssertEqual(l.zone("b1")?.rect, PixelRect(x: 1920, y: 0, width: 1920, height: 1080))
        XCTAssertEqual(l.zone("b2")?.rect, PixelRect(x: 1920, y: 1080, width: 1920, height: 1080))
    }

    func testEqualizeLinkedConflictIsRejected() {
        // c sits right of b2 only; equalizing a+b1 would push b2's left edge past c's minimum room.
        var l = splitRight()
        l.zones[2] = Zone(id: "b2", rect: PixelRect(x: 1000, y: 1080, width: 900, height: 1080))
        l.zones.append(Zone(id: "c", rect: PixelRect(x: 1900, y: 1080, width: 1940, height: 1080)))
        XCTAssertThrowsError(try editor.equalize(["a", "b1"], axis: .horizontal, in: l)) {
            XCTAssertEqual($0 as? LayoutEditError, .linkedNeighborConflict)
        }
    }

    func testEqualizeRequiresGridAlignedSelection() {
        // Selecting a zone spanning two columns is not a single row of columns.
        let l = ZoneLayout(name: "T", displayKey: key4K, usableRect: usable, zones: [
            Zone(id: "wide", rect: PixelRect(x: 0, y: 0, width: 3840, height: 1080)),
            Zone(id: "l", rect: PixelRect(x: 0, y: 1080, width: 1000, height: 1080)),
            Zone(id: "r", rect: PixelRect(x: 1000, y: 1080, width: 2840, height: 1080)),
        ])
        XCTAssertThrowsError(try editor.equalize(["wide", "l", "r"], axis: .horizontal, in: l)) {
            XCTAssertEqual($0 as? LayoutEditError, .notAGrid)
        }
    }

    func testEqualizeGridEqualizesColumnsAndRows() throws {
        let l = ZoneLayout(name: "G", displayKey: key4K, usableRect: usable, zones: [
            Zone(id: "a", rect: PixelRect(x: 0, y: 0, width: 1000, height: 1080)),
            Zone(id: "b", rect: PixelRect(x: 1000, y: 0, width: 2840, height: 1080)),
            Zone(id: "c", rect: PixelRect(x: 0, y: 1080, width: 1000, height: 1080)),
            Zone(id: "d", rect: PixelRect(x: 1000, y: 1080, width: 2840, height: 1080)),
        ])
        let out = try editor.equalize(["a", "b", "c", "d"], axis: .horizontal, in: l)
        XCTAssertEqual(Set(out.zones.map(\.rect.width)), [1920])
    }

    func testSplitGivesRemainderToFirstHalf() throws {
        let l = try editor.split("c0", vertically: true, in: columns([1001]))
        XCTAssertEqual(l.zones.map(\.rect.width), [501, 500])
        XCTAssertEqual(l.zones[1].rect.x, 501)
        let h = try editor.split("c0", vertically: false, in: columns([1001], height: 1001))
        XCTAssertEqual(h.zones.map(\.rect.height), [501, 500])
    }

    func testMergeRectangularSelection() throws {
        let l = try editor.merge(["c1", "c0"], in: columns([1000, 1000, 1840]))
        XCTAssertEqual(l.zones.count, 2)
        XCTAssertEqual(l.zone("c0")?.rect, PixelRect(x: 0, y: 0, width: 2000, height: 2160))
    }

    func testMergeLShapeIsRejected() {
        XCTAssertThrowsError(try editor.merge(["a", "b2"], in: splitRight())) {
            XCTAssertEqual($0 as? LayoutEditError, .notRectangular)
        }
    }

    func testSetRectRejectsOverlap() {
        XCTAssertThrowsError(try editor.setRect(PixelRect(x: 0, y: 0, width: 2000, height: 2160), for: "c0", in: columns([1920, 1920]))) {
            XCTAssertEqual($0 as? LayoutEditError, .overlap)
        }
    }

    func testDelete() {
        XCTAssertEqual(editor.delete(["c0"], in: columns([1920, 1920])).zones.map(\.id), ["c1"])
    }

    func testEdgeSnapper() {
        let s = EdgeSnapper(threshold: 16)
        XCTAssertEqual(s.snap(1910, to: [1920, 1000]), 1920)
        XCTAssertEqual(s.snap(1900, to: [1920]), 1900)
        XCTAssertEqual(s.snap(1915, to: [1905, 1925]), 1905) // tie -> smaller
    }

    func testTemplatesAreValidAndExact() throws {
        let u = PixelRect(x: 0, y: 50, width: 3024, height: 1914)
        for t in LayoutTemplate.allCases {
            let l = t.makeLayout(name: t.title, key: key4K, usable: u)
            XCTAssertNoThrow(try l.validate(minZoneSize: 64), t.title)
            XCTAssertNotNil(ZoneSelector.rectangularUnion(l.zones), t.title)
        }
        let three = LayoutTemplate.threeColumns.makeLayout(name: "3", key: key4K, usable: u)
        XCTAssertEqual(three.zones.map(\.rect.width), [1008, 1008, 1008])
    }
}
