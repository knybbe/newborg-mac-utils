import AppKit
import XCTest
@testable import NewborgCore

@MainActor
final class OverlayAlertTests: XCTestCase {
    private final class FakeWindow: MouseEventIgnoring {
        var ignoresMouseEvents: Bool
        init(_ v: Bool) { ignoresMouseEvents = v }
    }

    private struct Boom: Error {}

    func testAlertAboveStatusBarOverlay() {
        // The layout editor overlay sits at .statusBar (25); a plain NSAlert is .modalPanel (8).
        let level = OverlayAlert.alertLevel(above: [.statusBar])
        XCTAssertGreaterThan(level.rawValue, NSWindow.Level.statusBar.rawValue)
        XCTAssertGreaterThanOrEqual(level.rawValue, NSWindow.Level.popUpMenu.rawValue)
        XCTAssertGreaterThan(level.rawValue, NSWindow.Level.modalPanel.rawValue)
    }

    func testHigherOverlayGivesHigherAlert() {
        let base = OverlayAlert.alertLevel(above: [.statusBar])
        let high = OverlayAlert.alertLevel(above: [.screenSaver])
        XCTAssertGreaterThan(high.rawValue, NSWindow.Level.screenSaver.rawValue)
        XCTAssertGreaterThan(high.rawValue, base.rawValue)
    }

    func testCoversEveryOverlay() {
        let level = OverlayAlert.alertLevel(above: [.floating, .screenSaver, .statusBar])
        XCTAssertGreaterThan(level.rawValue, NSWindow.Level.screenSaver.rawValue)
        XCTAssertEqual(OverlayAlert.alertLevel(above: []), .popUpMenu)
    }

    func testClickThroughDuringBodyAndRestoredAfter() {
        let a = FakeWindow(false), b = FakeWindow(true), c = FakeWindow(false)
        let r = OverlayAlert.withClickThrough([a, b, c]) { () -> Int in
            XCTAssertTrue(a.ignoresMouseEvents && b.ignoresMouseEvents && c.ignoresMouseEvents)
            return 7
        }
        XCTAssertEqual(r, 7)
        XCTAssertFalse(a.ignoresMouseEvents)
        XCTAssertTrue(b.ignoresMouseEvents)
        XCTAssertFalse(c.ignoresMouseEvents)
    }

    func testClickThroughRestoredWhenBodyThrows() {
        let a = FakeWindow(false)
        XCTAssertThrowsError(try OverlayAlert.withClickThrough([a]) { () throws -> Void in throw Boom() })
        XCTAssertFalse(a.ignoresMouseEvents)
    }

    func testCenteredOnGivenScreen() {
        // A second display to the right of the primary one.
        let screen = CGRect(x: 1512, y: 0, width: 1920, height: 1080)
        let o = OverlayAlert.centeredOrigin(for: CGSize(width: 420, height: 160), in: screen)
        XCTAssertEqual(o, CGPoint(x: 1512 + 750, y: 460))
    }
}
