import XCTest
@testable import NewborgCore

@MainActor
final class PopoverSizingTests: XCTestCase {
    func testTypicalContentFitsWithoutScroll() {
        // A 900pt-visible laptop screen must fit the tallest panel (~600pt) without scrolling.
        XCTAssertFalse(PopoverSizing.needsScroll(contentHeight: 600, screenVisibleHeight: 875))
        XCTAssertGreaterThan(PopoverSizing.maxPanelHeight(screenVisibleHeight: 875), 470)
    }
    func testCappedOnlyByScreen() {
        XCTAssertEqual(PopoverSizing.maxPanelHeight(screenVisibleHeight: 1000), 1000 - PopoverSizing.reservedChrome)
        XCTAssertTrue(PopoverSizing.needsScroll(contentHeight: 2000, screenVisibleHeight: 1000))
    }
    func testUnknownScreenIsUncapped() {
        XCTAssertEqual(PopoverSizing.maxPanelHeight(screenVisibleHeight: nil), .infinity)
    }
    func testTinyScreenKeepsMinimum() {
        XCTAssertEqual(PopoverSizing.maxPanelHeight(screenVisibleHeight: 300), PopoverSizing.minimumPanelHeight)
    }
}
