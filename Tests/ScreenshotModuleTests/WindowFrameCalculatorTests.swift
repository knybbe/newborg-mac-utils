// Adapted from MacScreenshot (https://github.com/knybbe/MacScreenshot, commit cf35b00).
// Copyright (c) 2026 knybbe. MIT License — see THIRD_PARTY_NOTICES.md.
import XCTest
@testable import ScreenshotModule

@MainActor
final class WindowFrameCalculatorTests: XCTestCase {

    let screenBounds = CGRect(x: 0, y: 25, width: 1920, height: 1030) // standard 1080p display with menu bar

    func testWindowFitsWithoutMoving() {
        let current = CGRect(x: 100, y: 100, width: 600, height: 400)
        let targetSize = CGSize(width: 800, height: 600)
        
        let result = WindowFrameCalculator.calculateAdjustedFrame(
            currentFrame: current,
            targetSize: targetSize,
            aspectRatio: AspectRatio.ratio4x3,
            screenVisibleRect: screenBounds
        )

        XCTAssertEqual(result.origin.x, 100)
        XCTAssertEqual(result.origin.y, 100)
        XCTAssertEqual(result.width, 800)
        XCTAssertEqual(result.height, 600)
    }

    func testWindowOverflowsRight_MovesLeft() {
        // Window located near right edge (x = 1500)
        let current = CGRect(x: 1500, y: 100, width: 400, height: 300)
        let targetSize = CGSize(width: 700, height: 500) // 1500 + 700 = 2200 > 1920

        let result = WindowFrameCalculator.calculateAdjustedFrame(
            currentFrame: current,
            targetSize: targetSize,
            aspectRatio: nil,
            screenVisibleRect: screenBounds
        )

        // Should move left to 1920 - 700 = 1220
        XCTAssertEqual(result.origin.x, 1220)
        XCTAssertEqual(result.origin.y, 100)
        XCTAssertEqual(result.width, 700)
        XCTAssertEqual(result.height, 500)
        XCTAssertEqual(result.maxX, 1920)
    }

    func testWindowOverflowsBottom_MovesUp() {
        // Window located near bottom edge (y = 800)
        let current = CGRect(x: 200, y: 800, width: 500, height: 200)
        let targetSize = CGSize(width: 500, height: 600) // 800 + 600 = 1400 > 1055 (25 + 1030)

        let result = WindowFrameCalculator.calculateAdjustedFrame(
            currentFrame: current,
            targetSize: targetSize,
            aspectRatio: nil,
            screenVisibleRect: screenBounds
        )

        // Should move up to 1055 - 600 = 455
        XCTAssertEqual(result.origin.x, 200)
        XCTAssertEqual(result.origin.y, 455)
        XCTAssertEqual(result.width, 500)
        XCTAssertEqual(result.height, 600)
        XCTAssertEqual(result.maxY, 1055)
    }

    func testWindowOverflowsBoth_MovesLeftAndUp() {
        let current = CGRect(x: 1600, y: 800, width: 300, height: 200)
        let targetSize = CGSize(width: 800, height: 500)

        let result = WindowFrameCalculator.calculateAdjustedFrame(
            currentFrame: current,
            targetSize: targetSize,
            aspectRatio: nil,
            screenVisibleRect: screenBounds
        )

        XCTAssertEqual(result.origin.x, 1920 - 800) // 1120
        XCTAssertEqual(result.origin.y, 1055 - 500) // 555
        XCTAssertEqual(result.width, 800)
        XCTAssertEqual(result.height, 500)
    }

    func testSuperUltrawide_ScalesDownProportionallyWhenExceedingScreenWidth() {
        // User requests 32:9 preserving height (H = 800 -> W = 800 * 32/9 = 2844.4 > 1920 screen width)
        let current = CGRect(x: 500, y: 200, width: 800, height: 800)
        let targetSize = CGSize(width: 2844, height: 800)

        let result = WindowFrameCalculator.calculateAdjustedFrame(
            currentFrame: current,
            targetSize: targetSize,
            aspectRatio: AspectRatio.ratio32x9,
            screenVisibleRect: screenBounds
        )

        // Width must be capped to screen width (1920)
        XCTAssertEqual(result.width, 1920)
        // Height must scale down proportionally: round(1920 / (32/9)) = 540
        XCTAssertEqual(result.height, 540)
        // Moved to left edge
        XCTAssertEqual(result.origin.x, 0)
        // Y position fits (200 + 540 = 740 <= 1055)
        XCTAssertEqual(result.origin.y, 200)
    }

    func testTallAspect_ScalesDownProportionallyWhenExceedingScreenHeight() {
        // User requests 4:9 preserving width (W = 1000 -> H = 1000 / (4/9) = 2250 > 1030 screen height)
        let current = CGRect(x: 500, y: 500, width: 1000, height: 400)
        let targetSize = CGSize(width: 1000, height: 2250)

        let result = WindowFrameCalculator.calculateAdjustedFrame(
            currentFrame: current,
            targetSize: targetSize,
            aspectRatio: AspectRatio.ratio4x9,
            screenVisibleRect: screenBounds
        )

        // Height must be capped to screen height (1030)
        XCTAssertEqual(result.height, 1030)
        // Width must scale down proportionally: round(1030 * 4/9) = 458
        XCTAssertEqual(result.width, 458)
        // Moved up to top edge (y = 25)
        XCTAssertEqual(result.origin.y, 25)
        // X position fits
        XCTAssertEqual(result.origin.x, 500)
    }
}
