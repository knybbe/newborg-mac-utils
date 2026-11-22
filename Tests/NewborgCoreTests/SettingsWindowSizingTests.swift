import XCTest
@testable import NewborgCore

@MainActor
final class SettingsWindowSizingTests: XCTestCase {
    let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)

    func testDefaultIsReadable() {
        XCTAssertFalse(SettingsWindowSizing.isUnusable(SettingsWindowSizing.defaultContentSize))
        XCTAssertGreaterThanOrEqual(SettingsWindowSizing.defaultContentWidth, SettingsWindowSizing.minimumContentWidth)
        XCTAssertGreaterThanOrEqual(SettingsWindowSizing.defaultContentHeight, SettingsWindowSizing.minimumContentHeight)
    }

    func testTinyIntrinsicSizeIsUnusable() {
        // Reproduces the NavigationSplitView intrinsic size observed on macOS (~298×112).
        XCTAssertTrue(SettingsWindowSizing.isUnusable(CGSize(width: 298, height: 112)))
        XCTAssertTrue(SettingsWindowSizing.isUnusable(CGSize(width: 242, height: 112)))
        XCTAssertTrue(SettingsWindowSizing.isUnusable(CGSize(width: 680, height: 100)))
    }

    func testOpenReplacesUnusableCurrentWithDefaultClamped() {
        let s = SettingsWindowSizing.contentSizeForOpen(current: CGSize(width: 298, height: 112), visibleScreen: screen)
        XCTAssertEqual(s.width, SettingsWindowSizing.defaultContentWidth)
        XCTAssertEqual(s.height, SettingsWindowSizing.defaultContentHeight)
    }

    func testOpenKeepsUsableCurrentSize() {
        let s = SettingsWindowSizing.contentSizeForOpen(current: CGSize(width: 800, height: 600), visibleScreen: screen)
        XCTAssertEqual(s, CGSize(width: 800, height: 600))
    }

    func testClampedToVisibleScreen() {
        // On a short display, never go below the usable minimum (prefer min over a clipped “fit”).
        let shortScreen = CGRect(x: 0, y: 0, width: 700, height: 500)
        let short = SettingsWindowSizing.clampedContentSize(CGSize(width: 2000, height: 2000), visibleScreen: shortScreen)
        XCTAssertEqual(short.width, SettingsWindowSizing.minimumContentWidth)
        XCTAssertEqual(short.height, SettingsWindowSizing.minimumContentHeight)

        let bigScreen = CGRect(x: 0, y: 0, width: 3000, height: 2000)
        let capped = SettingsWindowSizing.clampedContentSize(CGSize(width: 5000, height: 4000), visibleScreen: bigScreen)
        XCTAssertEqual(capped.width, 3000 - SettingsWindowSizing.screenChromePadding)
        XCTAssertEqual(capped.height, 2000 - SettingsWindowSizing.screenChromePadding)

        let ok = SettingsWindowSizing.clampedContentSize(CGSize(width: 100, height: 100), visibleScreen: screen)
        XCTAssertEqual(ok.width, SettingsWindowSizing.minimumContentWidth)
        XCTAssertEqual(ok.height, SettingsWindowSizing.minimumContentHeight)
    }
}
