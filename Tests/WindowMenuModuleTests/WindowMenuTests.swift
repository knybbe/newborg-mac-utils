import XCTest
@testable import WindowMenuModule

@MainActor
final class WindowMenuTests: XCTestCase {
    func testShortcutDefaultsToCommand() {
        let k = ShortcutFormatter.keyEquivalent(cmdChar: "S", modifiers: 0)
        XCTAssertEqual(k?.key, "s")
        XCTAssertEqual(k?.flags, [.command])
        XCTAssertEqual(ShortcutFormatter.label(cmdChar: "S", modifiers: 0), "⌘S")
    }

    func testShortcutModifierBits() {
        XCTAssertEqual(ShortcutFormatter.label(cmdChar: "S", modifiers: 1), "⇧⌘S")
        XCTAssertEqual(ShortcutFormatter.label(cmdChar: "F", modifiers: 4 | 8), "⌃F")
        XCTAssertEqual(ShortcutFormatter.label(cmdChar: "M", modifiers: 2 | 4), "⌃⌥⌘M")
    }

    func testNoShortcut() {
        XCTAssertNil(ShortcutFormatter.keyEquivalent(cmdChar: nil, modifiers: 0))
        XCTAssertNil(ShortcutFormatter.keyEquivalent(cmdChar: "", modifiers: 0))
    }

    func testSeparatorAndItemBuilding() {
        XCTAssertTrue(MenuNode(title: "").isSeparator)
        XCTAssertTrue(MenuNode(title: "").makeItem().isSeparatorItem)
        let item = MenuNode(title: "Bold", isEnabled: false, isChecked: true, cmdChar: "B", cmdModifiers: 0).makeItem()
        XCTAssertEqual(item.title, "Bold")
        XCTAssertFalse(item.isEnabled)
        XCTAssertEqual(item.state, .on)
        XCTAssertEqual(item.keyEquivalent, "b")
    }

    let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    // Window top-left global: (100,100) size 800x600. Traffic-light cluster spans close→zoom.
    let window = CGRect(x: 100, y: 100, width: 800, height: 600)
    let lights = CGRect(x: 112, y: 106, width: 54, height: 16)

    func testCollapsedHoverBandSitsOverTrafficLights() {
        let r = StripPlacement.collapsedFrame(window: window, trafficLights: lights, screen: screen)
        XCTAssertEqual(r?.height, StripPlacement.hoverBandHeight)
        XCTAssertEqual(r?.minX, lights.minX)
        XCTAssertEqual(r?.width, max(lights.width, StripPlacement.collapsedMinWidth))
        // Band hangs from the window's top edge downward.
        XCTAssertEqual(r?.minY, window.minY)
        XCTAssertEqual(StripPlacement.leaveDismissGrace, 0.42, accuracy: 0.001)
        XCTAssertEqual(StripPlacement.windowCornerRadius, 20)
        XCTAssertEqual(StripPlacement.hoverBandOpacity, 0.4, accuracy: 0.001)
    }

    func testExpandedStripFillsTitleBarWidth() {
        let r = StripPlacement.expandedFrame(window: window, trafficLights: lights, screen: screen)
        XCTAssertEqual(r?.minX, window.minX)
        XCTAssertEqual(r?.width, window.width)
        XCTAssertEqual(r?.minY, window.minY)
        XCTAssertGreaterThanOrEqual(r?.height ?? 0, 28)
    }

    func testCollapsedFallbackWithoutTrafficLights() {
        let r = StripPlacement.collapsedFrame(window: window, trafficLights: nil, screen: screen)
        XCTAssertEqual(r?.minX, window.minX + 7)
        XCTAssertEqual(r?.width, StripPlacement.collapsedMinWidth)
    }

    func testHiddenWhenTitleBarOffScreen() {
        let off = CGRect(x: 0, y: -40, width: 800, height: 300)
        XCTAssertNil(StripPlacement.collapsedFrame(window: off, trafficLights: lights, screen: screen))
        XCTAssertNil(StripPlacement.expandedFrame(window: off, trafficLights: lights, screen: screen))
    }
}
