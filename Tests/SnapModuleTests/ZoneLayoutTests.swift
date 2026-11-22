import XCTest
import NewborgCore
@testable import SnapModule

let specExample = """
{
  "schemaVersion": 1,
  "coordinateSpace": "display-mode-pixels-top-left",
  "layouts": [{
    "id": "ceba00d0-6f24-4de6-b1fc-69c7ceae3cab",
    "name": "Two equal columns",
    "displayKey": {
      "vendorId": 1234, "productId": 5678,
      "pixelWidth": 3840, "pixelHeight": 2160,
      "logicalWidth": 3840, "logicalHeight": 2160,
      "rotationDegrees": 0
    },
    "usableRect": {"x": 0, "y": 24, "width": 3840, "height": 2136},
    "zones": [
      {"id": "left", "rect": {"x": 0, "y": 24, "width": 1920, "height": 2136}},
      {"id": "right", "rect": {"x": 1920, "y": 24, "width": 1920, "height": 2136}}
    ]
  }],
  "assignments": [{
    "displayKey": {
      "vendorId": 1234, "productId": 5678,
      "pixelWidth": 3840, "pixelHeight": 2160,
      "logicalWidth": 3840, "logicalHeight": 2160,
      "rotationDegrees": 0
    },
    "layoutId": "ceba00d0-6f24-4de6-b1fc-69c7ceae3cab"
  }]
}
"""

let key4K = DisplayLayoutKey(vendorId: 1234, productId: 5678, pixelWidth: 3840, pixelHeight: 2160,
                             logicalWidth: 3840, logicalHeight: 2160, rotationDegrees: 0)

func layout(_ zones: [Zone], usable: PixelRect = PixelRect(x: 0, y: 0, width: 400, height: 200)) -> ZoneLayout {
    ZoneLayout(id: UUID(), name: "Test", displayKey: key4K, usableRect: usable, zones: zones)
}

@MainActor
final class ZoneLayoutTests: XCTestCase {
    func testSpecExampleDecodesValidatesAndRoundTrips() throws {
        let doc = try LayoutDocument.decode(Data(specExample.utf8))
        XCTAssertEqual(doc.layouts.count, 1)
        XCTAssertEqual(doc.layouts[0].zones.map(\.id), ["left", "right"])
        XCTAssertEqual(doc.assignments[0].layoutId, doc.layouts[0].id)
        let again = try LayoutDocument.decode(doc.encode())
        XCTAssertEqual(again, doc)
    }

    func testNonIntegralCoordinatesAreRejected() {
        let bad = specExample.replacingOccurrences(of: "\"width\": 1920, \"height\": 2136}}", with: "\"width\": 1920.5, \"height\": 2136}}")
        XCTAssertThrowsError(try LayoutDocument.decode(Data(bad.utf8))) { error in
            guard case LayoutDocumentError.malformed = error else { return XCTFail("\(error)") }
        }
    }

    func testUnknownSchemaIsRejected() {
        let bad = specExample.replacingOccurrences(of: "\"schemaVersion\": 1", with: "\"schemaVersion\": 2")
        XCTAssertThrowsError(try LayoutDocument.decode(Data(bad.utf8))) { error in
            XCTAssertEqual(error as? LayoutDocumentError, .unsupportedSchema(2))
        }
    }

    func testOversizedPayloadIsRejectedBeforeParsing() {
        let big = Data(count: 6 * 1024 * 1024)
        XCTAssertThrowsError(try LayoutDocument.decode(big)) { error in
            XCTAssertEqual(error as? LayoutDocumentError, .tooLarge)
        }
    }

    func testOverlapIsRejected() {
        let l = layout([Zone(id: "a", rect: PixelRect(x: 0, y: 0, width: 200, height: 200)),
                        Zone(id: "b", rect: PixelRect(x: 199, y: 0, width: 201, height: 200))])
        XCTAssertThrowsError(try l.validate()) { XCTAssertEqual($0 as? LayoutValidationError, .overlap("a", "b")) }
    }

    func testOutOfBoundsIsRejected() {
        let l = layout([Zone(id: "a", rect: PixelRect(x: 0, y: 0, width: 401, height: 200))])
        XCTAssertThrowsError(try l.validate()) { XCTAssertEqual($0 as? LayoutValidationError, .outOfBounds("a")) }
    }

    func testDuplicateIdsAreRejected() {
        let l = layout([Zone(id: "a", rect: PixelRect(x: 0, y: 0, width: 100, height: 100)),
                        Zone(id: "a", rect: PixelRect(x: 100, y: 0, width: 100, height: 100))])
        XCTAssertThrowsError(try l.validate()) { XCTAssertEqual($0 as? LayoutValidationError, .duplicateId("a")) }
    }

    func testTooSmallIsRejected() {
        let l = layout([Zone(id: "a", rect: PixelRect(x: 0, y: 0, width: 20, height: 100))])
        XCTAssertThrowsError(try l.validate(minZoneSize: 64)) { XCTAssertEqual($0 as? LayoutValidationError, .tooSmall("a")) }
    }

    func testTooManyZonesIsRejected() {
        let zones = (0..<257).map { Zone(id: "z\($0)", rect: PixelRect(x: $0, y: 0, width: 1, height: 1)) }
        let l = layout(zones, usable: PixelRect(x: 0, y: 0, width: 1000, height: 10))
        XCTAssertThrowsError(try l.validate(minZoneSize: 1)) { XCTAssertEqual($0 as? LayoutValidationError, .tooManyZones) }
    }

    func testGapsAreAllowed() throws {
        let l = layout([Zone(id: "a", rect: PixelRect(x: 0, y: 0, width: 100, height: 200)),
                        Zone(id: "b", rect: PixelRect(x: 300, y: 0, width: 100, height: 200))])
        XCTAssertNoThrow(try l.validate())
    }

    func testAssignmentToMissingLayoutIsRejected() {
        let bad = specExample.replacingOccurrences(of: "\"layoutId\": \"ceba00d0-6f24-4de6-b1fc-69c7ceae3cab\"",
                                                   with: "\"layoutId\": \"00000000-0000-0000-0000-000000000000\"")
        XCTAssertThrowsError(try LayoutDocument.decode(Data(bad.utf8))) {
            XCTAssertEqual($0 as? LayoutDocumentError, .danglingAssignment)
        }
    }
}
