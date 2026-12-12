// Adapted from MacScreenshot (https://github.com/knybbe/MacScreenshot, commit cf35b00).
// Copyright (c) 2026 knybbe. MIT License — see THIRD_PARTY_NOTICES.md.
import XCTest
@testable import ScreenshotModule

@MainActor
final class AspectRatioTests: XCTestCase {
    
    func testAspectRatioCalculation() {
        let ratio16x9 = AspectRatio.ratio16x9
        XCTAssertEqual(ratio16x9.widthRatio, 16)
        XCTAssertEqual(ratio16x9.heightRatio, 9)
        XCTAssertEqual(ratio16x9.ratio, 16.0 / 9.0, accuracy: 0.0001)
        
        let ratio4x3 = AspectRatio.ratio4x3
        XCTAssertEqual(ratio4x3.ratio, 4.0 / 3.0, accuracy: 0.0001)
        
        let ratio1x1 = AspectRatio.ratio1x1
        XCTAssertEqual(ratio1x1.ratio, 1.0, accuracy: 0.0001)

        // New :9 series tests
        XCTAssertEqual(AspectRatio.ratio4x9.ratio, 4.0 / 9.0, accuracy: 0.0001)
        XCTAssertEqual(AspectRatio.ratio8x9.ratio, 8.0 / 9.0, accuracy: 0.0001)
        XCTAssertEqual(AspectRatio.ratio12x9.ratio, 12.0 / 9.0, accuracy: 0.0001)
        XCTAssertEqual(AspectRatio.ratio24x9.ratio, 24.0 / 9.0, accuracy: 0.0001)
        XCTAssertEqual(AspectRatio.ratio32x9.ratio, 32.0 / 9.0, accuracy: 0.0001)
        XCTAssertEqual(AspectRatio.ratio40x9.ratio, 40.0 / 9.0, accuracy: 0.0001)
    }

    func testModularNineSeriesPreservation() {
        let baseHeight: CGFloat = 900

        // Testing preserve height across the :9 family
        XCTAssertEqual(round(baseHeight * AspectRatio.ratio4x9.ratio), 400)
        XCTAssertEqual(round(baseHeight * AspectRatio.ratio8x9.ratio), 800)
        XCTAssertEqual(round(baseHeight * AspectRatio.ratio12x9.ratio), 1200)
        XCTAssertEqual(round(baseHeight * AspectRatio.ratio16x9.ratio), 1600)
        XCTAssertEqual(round(baseHeight * AspectRatio.ratio24x9.ratio), 2400)
        XCTAssertEqual(round(baseHeight * AspectRatio.ratio32x9.ratio), 3200)
        XCTAssertEqual(round(baseHeight * AspectRatio.ratio40x9.ratio), 4000)
    }

    func testProportionalResizePreserveWidth() {
        let initialWidth: CGFloat = 1920
        let ratio16x9 = AspectRatio.ratio16x9

        // Height should adjust to 1080
        let newHeight = round(initialWidth / ratio16x9.ratio)
        XCTAssertEqual(newHeight, 1080)

        // For 4:3
        let ratio4x3 = AspectRatio.ratio4x3
        let newHeight4x3 = round(initialWidth / ratio4x3.ratio)
        XCTAssertEqual(newHeight4x3, 1440)
    }

    func testProportionalResizePreserveHeight() {
        let initialHeight: CGFloat = 1080
        let ratio16x9 = AspectRatio.ratio16x9

        // Width should adjust to 1920
        let newWidth = round(initialHeight * ratio16x9.ratio)
        XCTAssertEqual(newWidth, 1920)

        // For 1:1
        let ratio1x1 = AspectRatio.ratio1x1
        let newWidth1x1 = round(initialHeight * ratio1x1.ratio)
        XCTAssertEqual(newWidth1x1, 1080)
    }

    func testStandardPresets() {
        let presets = WindowSizePreset.standardPresets
        XCTAssertFalse(presets.isEmpty)
        
        let hd1080 = presets.first(where: { $0.id == "1080p" })
        XCTAssertNotNil(hd1080)
        XCTAssertEqual(hd1080?.width, 1920)
        XCTAssertEqual(hd1080?.height, 1080)
        XCTAssertEqual(hd1080?.aspectRatioDescription, "16:9")
    }
}
