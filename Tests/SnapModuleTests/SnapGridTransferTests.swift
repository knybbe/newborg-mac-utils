import XCTest
import NewborgCore
@testable import SnapModule

/// The repo's cross-platform golden files (docs/fixtures). SPM tests here have no bundle
/// resources, so resolve them from this source file: Tests/SnapModuleTests/ → ../../docs/fixtures.
func snapGridFixtureURL(_ name: String, file: String = #filePath) -> URL {
    URL(fileURLWithPath: file)
        .deletingLastPathComponent()   // SnapModuleTests
        .deletingLastPathComponent()   // Tests
        .deletingLastPathComponent()   // repo root
        .appendingPathComponent("docs/fixtures/\(name)")
}

func snapGridFixtureText(_ name: String) throws -> String {
    try String(contentsOf: snapGridFixtureURL(name), encoding: .utf8)
}

let goldenWindows = "snap-grid-golden-windows.json"
let goldenMac = "snap-grid-golden-mac.json"

@MainActor
final class SnapGridTransferTests: XCTestCase {
    private func assertGridError(_ text: String, _ expected: SnapGridError, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try SnapGridTransfer.decode(text), file: file, line: line) { error in
            XCTAssertEqual(error as? SnapGridError, expected, file: file, line: line)
            XCTAssertFalse((error as? LocalizedError)?.errorDescription?.isEmpty ?? true, file: file, line: line)
        }
    }

    // MARK: Golden files

    func testDecodesWindowsGolden() throws {
        let g = try SnapGridTransfer.decode(try snapGridFixtureText(goldenWindows))
        XCTAssertEqual(g.format, "newborg-snap-grid")
        XCTAssertEqual(g.schemaVersion, 1)
        XCTAssertEqual(g.app, "Newborg Win Utils")
        XCTAssertEqual(g.appVersion, "0.1.4")
        XCTAssertEqual(g.platform, "Windows")
        XCTAssertEqual(g.displayName, "DELL U4320Q")
        XCTAssertEqual(g.sourceName, "DELL U4320Q")
        XCTAssertEqual(g.display, SnapGridDisplay(pixelWidth: 3840, pixelHeight: 2160, logicalWidth: 2560, logicalHeight: 1440,
                                                  rotationDegrees: 0, vendorId: 4268, productId: 41120, scalePercent: 150))
        XCTAssertEqual(g.layout.name, "Home")
        XCTAssertEqual(g.layout.usableRect, PixelRect(x: 0, y: 0, width: 3840, height: 2112))
        XCTAssertEqual(g.layout.zones, [
            Zone(id: "zone-1", rect: PixelRect(x: 0, y: 0, width: 1280, height: 2112)),
            Zone(id: "zone-2", rect: PixelRect(x: 1280, y: 0, width: 1280, height: 2112)),
            Zone(id: "zone-3", rect: PixelRect(x: 2560, y: 0, width: 1280, height: 2112)),
        ])
    }

    func testDecodesMacGolden() throws {
        let g = try SnapGridTransfer.decode(try snapGridFixtureText(goldenMac))
        XCTAssertEqual(g.app, "Newborg Mac Utils")
        XCTAssertEqual(g.appVersion, "0.1.15")
        XCTAssertEqual(g.platform, "macOS")
        XCTAssertEqual(g.displayName, "LG HDR 4K")
        XCTAssertEqual(g.display.pixelWidth, 3840)
        XCTAssertEqual(g.display.pixelHeight, 2160)
        XCTAssertEqual(g.display.logicalWidth, 1920)
        XCTAssertEqual(g.display.logicalHeight, 1080)
        XCTAssertEqual(g.display.vendorId, 19501)
        XCTAssertEqual(g.display.productId, 29459)
        XCTAssertNil(g.display.scalePercent)
        XCTAssertEqual(g.layout.name, "Rows")
        XCTAssertEqual(g.layout.usableRect, PixelRect(x: 0, y: 50, width: 3840, height: 2110))
        XCTAssertEqual(g.layout.zones.map(\.id), ["zone-1", "zone-2"])
        XCTAssertEqual(g.layout.zones[1].rect, PixelRect(x: 0, y: 1105, width: 3840, height: 1055))
    }

    /// Re-encoding a golden file gives the same JSON value (key order/whitespace aside).
    func testReencodedGoldensEqualGoldenValues() throws {
        for name in [goldenWindows, goldenMac] {
            let data = try Data(contentsOf: snapGridFixtureURL(name))
            let grid = try SnapGridTransfer.decode(data: data)
            let original = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
            let again = try XCTUnwrap(JSONSerialization.jsonObject(with: grid.encode()) as? NSDictionary)
            XCTAssertEqual(original, again, name)
        }
    }

    func testEncodeIsPrettySortedAndHasNoMachineData() throws {
        let l = LayoutTemplate.twoColumns.makeLayout(name: "Desk", key: key4K, usable: PixelRect(x: 0, y: 50, width: 3840, height: 2110))
        let text = try SnapGridTransfer(layout: l, displayName: "  Studio Display  ", appVersion: "0.1.15").encodedString()
        XCTAssertTrue(text.contains("\n  \"app\" : \"Newborg Mac Utils\""), text)
        let keys = ["\"app\"", "\"appVersion\"", "\"display\"", "\"displayName\"", "\"format\"", "\"layout\"", "\"platform\"", "\"schemaVersion\""]
        let positions = keys.compactMap { text.range(of: $0)?.lowerBound }
        XCTAssertEqual(positions.count, keys.count)
        XCTAssertEqual(positions, positions.sorted(), "top-level keys must be sorted")
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        XCTAssertEqual(obj["displayName"] as? String, "Studio Display")
        XCTAssertEqual(obj["platform"] as? String, "macOS")
        let layout = try XCTUnwrap(obj["layout"] as? [String: Any])
        XCTAssertEqual(Set(layout.keys), ["name", "usableRect", "zones"])
        XCTAssertFalse(text.contains(l.id.uuidString))
        XCTAssertFalse(text.contains("displayKey"))
    }

    func testEncodeDecodeRoundTrip() throws {
        let l = LayoutTemplate.grid3x2.makeLayout(name: "Grid", key: key4K, usable: PixelRect(x: 0, y: 50, width: 3840, height: 2110))
        let g = SnapGridTransfer(layout: l, displayName: String(repeating: "N", count: 200), appVersion: "9.9.9")
        XCTAssertEqual(g.displayName?.count, 120)
        let back = try SnapGridTransfer.decode(try g.encodedString())
        XCTAssertEqual(back, g)
        XCTAssertEqual(back.zoneLayout(key: key4K).zones, l.zones)
    }

    func testWhitespaceAndUnknownFieldsAreAccepted() throws {
        let text = try snapGridFixtureText(goldenWindows)
        let padded = "\n\n   " + text.replacingOccurrences(of: "\"app\":", with: "\"futureField\": [1, 2],\n  \"app\":") + "\n\t "
        XCTAssertEqual(try SnapGridTransfer.decode(padded), try SnapGridTransfer.decode(text))
    }

    func testMissingOptionalFieldsUseDefaults() throws {
        let text = """
        {"format":"newborg-snap-grid","schemaVersion":1,
         "display":{"pixelWidth":100,"pixelHeight":50,"logicalWidth":100,"logicalHeight":50},
         "layout":{"name":"Tiny","usableRect":{"x":0,"y":0,"width":100,"height":50},
                   "zones":[{"id":"a","rect":{"x":0,"y":0,"width":100,"height":50}}]}}
        """
        let g = try SnapGridTransfer.decode(text)
        XCTAssertEqual(g.display.rotationDegrees, 0)
        XCTAssertNil(g.displayName)
        XCTAssertEqual(g.sourceName, "Unknown display")
        XCTAssertNil(g.platform)
    }

    // MARK: Refusals

    func testWrongFormatIsNotAGrid() throws {
        let text = try snapGridFixtureText(goldenWindows).replacingOccurrences(of: "newborg-snap-grid", with: "someone-elses-grid")
        assertGridError(text, .notAGrid)
        assertGridError("hello there", .notAGrid)
        assertGridError("[1, 2, 3]", .notAGrid)
    }

    func testNewerSchemaIsRefused() throws {
        let text = try snapGridFixtureText(goldenWindows).replacingOccurrences(of: "\"schemaVersion\": 1", with: "\"schemaVersion\": 2")
        assertGridError(text, .newerSchema(2))
        XCTAssertTrue(SnapGridError.newerSchema(2).errorDescription?.contains("newer version of Newborg") == true)
    }

    func testOlderOrInvalidSchemaIsMalformed() throws {
        let zero = try snapGridFixtureText(goldenWindows).replacingOccurrences(of: "\"schemaVersion\": 1", with: "\"schemaVersion\": 0")
        XCTAssertThrowsError(try SnapGridTransfer.decode(zero)) {
            guard case SnapGridError.malformed = $0 else { return XCTFail("\($0)") }
        }
    }

    func testMalformedJSONIsRefused() throws {
        let text = try snapGridFixtureText(goldenWindows)
        let truncated = String(text.dropLast(5))
        XCTAssertThrowsError(try SnapGridTransfer.decode(truncated)) {
            guard case SnapGridError.malformed = $0 else { return XCTFail("\($0)") }
        }
        let fractional = text.replacingOccurrences(of: "\"width\": 1280, \"x\": 2560", with: "\"width\": 1280.5, \"x\": 2560")
        XCTAssertThrowsError(try SnapGridTransfer.decode(fractional)) {
            guard case SnapGridError.malformed = $0 else { return XCTFail("\($0)") }
        }
        let noDisplay = text.replacingOccurrences(of: "\"display\":", with: "\"screen\":")
        XCTAssertThrowsError(try SnapGridTransfer.decode(noDisplay)) {
            guard case SnapGridError.malformed(let why) = $0 else { return XCTFail("\($0)") }
            XCTAssertTrue(why.contains("display"), why)
        }
    }

    func testOverlapIsRefused() throws {
        let text = try snapGridFixtureText(goldenWindows)
            .replacingOccurrences(of: "\"width\": 1280, \"x\": 1280", with: "\"width\": 1280, \"x\": 1200")
        assertGridError(text, .invalidLayout(.overlap("zone-1", "zone-2")))
    }

    func testZoneOutsideUsableIsRefused() throws {
        let text = try snapGridFixtureText(goldenWindows)
            .replacingOccurrences(of: "\"width\": 1280, \"x\": 2560", with: "\"width\": 1300, \"x\": 2560")
        assertGridError(text, .invalidLayout(.outOfBounds("zone-3")))
    }

    func testUsableOutsideScreenIsRefused() throws {
        let text = try snapGridFixtureText(goldenWindows)
            .replacingOccurrences(of: "\"usableRect\": { \"height\": 2112", with: "\"usableRect\": { \"height\": 2200")
        assertGridError(text, .usableOutsideScreen)
    }

    func testImpossibleDisplayIsRefused() throws {
        let text = try snapGridFixtureText(goldenWindows).replacingOccurrences(of: "\"pixelWidth\": 3840", with: "\"pixelWidth\": 40000")
        XCTAssertThrowsError(try SnapGridTransfer.decode(text)) {
            guard case SnapGridError.invalidDisplay = $0 else { return XCTFail("\($0)") }
        }
        let rot = try snapGridFixtureText(goldenWindows).replacingOccurrences(of: "\"rotationDegrees\": 0", with: "\"rotationDegrees\": 45")
        XCTAssertThrowsError(try SnapGridTransfer.decode(rot)) {
            guard case SnapGridError.invalidDisplay = $0 else { return XCTFail("\($0)") }
        }
    }

    func testEmptyIsRefused() {
        assertGridError("", .empty)
        assertGridError("  \n\t ", .empty)
    }

    func testNoZonesIsRefused() throws {
        let g = SnapGridTransfer(displayName: "X", display: SnapGridDisplay(pixelWidth: 100, pixelHeight: 100, logicalWidth: 100, logicalHeight: 100),
                                 layout: SnapGridLayout(name: "Empty", usableRect: PixelRect(x: 0, y: 0, width: 100, height: 100), zones: []))
        assertGridError(try g.encodedString(), .invalidLayout(.noZones))
    }

    func testBlankNameIsRefused() throws {
        let text = try snapGridFixtureText(goldenWindows).replacingOccurrences(of: "\"name\": \"Home\"", with: "\"name\": \"   \"")
        assertGridError(text, .invalidLayout(.emptyName))
    }

    func testOversizedInputIsRefused() {
        assertGridError(String(repeating: " ", count: SnapGridTransfer.maxBytes + 1), .tooLarge)
    }
}
