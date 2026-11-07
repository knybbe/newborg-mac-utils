import XCTest
@testable import WindowMenuModule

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

    func testStripSitsRightOfTrafficLights() {
        let r = StripPlacement.frame(window: CGRect(x: 100, y: 100, width: 800, height: 600),
                                     trafficLights: CGRect(x: 152, y: 106, width: 14, height: 16),
                                     desiredWidth: 300, screen: screen)
        XCTAssertEqual(r, CGRect(x: 174, y: 103, width: 300, height: 22))
    }

    func testStripShrinksToWindowAndHidesWhenTooNarrow() {
        let narrow = StripPlacement.frame(window: CGRect(x: 0, y: 30, width: 250, height: 300),
                                          trafficLights: CGRect(x: 52, y: 36, width: 14, height: 16), desiredWidth: 400, screen: screen)
        XCTAssertEqual(narrow?.width, 250 - 12 - 74)
        XCTAssertNil(StripPlacement.frame(window: CGRect(x: 0, y: 30, width: 100, height: 300),
                                          trafficLights: CGRect(x: 52, y: 36, width: 14, height: 16), desiredWidth: 400, screen: screen))
    }

    func testStripFallsBackWithoutTrafficLights() {
        let r = StripPlacement.frame(window: CGRect(x: 0, y: 40, width: 800, height: 300), trafficLights: nil, desiredWidth: 100, screen: screen)
        XCTAssertEqual(r?.minX, 78)
    }
}
