import XCTest
@testable import NewborgCore

@MainActor
final class PixelGeometryTests: XCTestCase {
    // Built-in Retina panel: 3024 x 1964 px shown as 1512 x 982 pt.
    let retina = DisplayGeometry(pixelWidth: 3024, pixelHeight: 1964,
                                 logicalFrame: CGRect(x: -1512, y: -982, width: 1512, height: 982),
                                 usableLogicalFrame: CGRect(x: -1512, y: -957, width: 1512, height: 957))

    func testRetinaMapsPixelsToHalfPoints() {
        let r = retina.globalRect(for: PixelRect(x: 0, y: 0, width: 1512, height: 982))
        XCTAssertEqual(r, CGRect(x: -1512, y: -982, width: 756, height: 491))
    }

    func testSharedEdgesStayShared() {
        let a = retina.globalRect(for: PixelRect(x: 0, y: 0, width: 1001, height: 10))
        let b = retina.globalRect(for: PixelRect(x: 1001, y: 0, width: 999, height: 10))
        XCTAssertEqual(a.maxX, b.minX)
    }

    func testScaledModeRoundsEdgesNotSizes() {
        // 3840 px canvas shown as 2560 pt (1.5 px per pt).
        let g = DisplayGeometry(pixelWidth: 3840, pixelHeight: 2160,
                                logicalFrame: CGRect(x: 0, y: 0, width: 2560, height: 1440),
                                usableLogicalFrame: CGRect(x: 0, y: 25, width: 2560, height: 1415))
        let left = g.globalRect(for: PixelRect(x: 0, y: 0, width: 1281, height: 2160))
        let right = g.globalRect(for: PixelRect(x: 1281, y: 0, width: 2559, height: 2160))
        XCTAssertEqual(left.maxX, right.minX)
        XCTAssertEqual(right.maxX, 2560)
        XCTAssertEqual(left.maxX, 854) // 1281 / 1.5 = 854
    }

    func testNonRetinaIsIdentity() {
        let g = DisplayGeometry(pixelWidth: 1920, pixelHeight: 1080,
                                logicalFrame: CGRect(x: 1512, y: 0, width: 1920, height: 1080),
                                usableLogicalFrame: CGRect(x: 1512, y: 0, width: 1920, height: 1080))
        XCTAssertEqual(g.globalRect(for: PixelRect(x: 10, y: 20, width: 30, height: 40)),
                       CGRect(x: 1522, y: 20, width: 30, height: 40))
    }

    func testPixelPointInvertsGlobalRect() {
        let p = retina.pixelPoint(for: CGPoint(x: -1512 + 100.25, y: -982 + 50))
        XCTAssertEqual(p, PixelPoint(x: 200, y: 100))
    }

    func testUsablePixelRect() {
        XCTAssertEqual(retina.usablePixelRect, PixelRect(x: 0, y: 50, width: 3024, height: 1914))
    }

    func testPixelRectBasics() {
        let a = PixelRect(x: 0, y: 0, width: 10, height: 10)
        let b = PixelRect(x: 10, y: 0, width: 10, height: 10)
        XCTAssertFalse(a.intersects(b))
        XCTAssertEqual(a.union(b), PixelRect(x: 0, y: 0, width: 20, height: 10))
        XCTAssertTrue(a.contains(PixelPoint(x: 0, y: 0)))
        XCTAssertFalse(a.contains(PixelPoint(x: 10, y: 0)))
        XCTAssertTrue(a.union(b).contains(b))
    }
}
