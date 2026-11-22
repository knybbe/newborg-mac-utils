import AppKit
import XCTest
@testable import NewborgCore

/// The 0.1.6 always-on tap and local mouse monitor stopped the status-item popover receiving clicks.
/// Idle hooks must never include either; they exist only during a snap drag.
@MainActor
final class PointerHookPlanTests: XCTestCase {
    let mouse: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp]

    func testIdleHasNoTapAndNoLocalMouseMonitor() {
        let p = PointerHookPlan.idle
        XCTAssertFalse(p.usesSessionTap)
        XCTAssertTrue(p.sessionTap.isEmpty)
        XCTAssertTrue(p.localMonitor.intersection(mouse).isEmpty)
        XCTAssertTrue(p.dragLocalMonitor.isEmpty)
        XCTAssertEqual(p.localMonitor, [.flagsChanged, .keyDown])
        XCTAssertEqual(p.globalMonitor, [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .flagsChanged, .keyDown])
        XCTAssertEqual(PointerHookPlan.plan(dragging: false), .idle)
    }

    func testDragAddsOnlyMouseHooks() {
        let p = PointerHookPlan.plan(dragging: true)
        XCTAssertEqual(p, .dragging)
        XCTAssertTrue(p.usesSessionTap)
        XCTAssertEqual(Set(p.sessionTap.map(\.rawValue)),
                       Set([CGEventType.leftMouseDown, .leftMouseDragged, .leftMouseUp].map(\.rawValue)))
        XCTAssertEqual(p.dragLocalMonitor, mouse)
        // The always-installed monitors are the same in both states.
        XCTAssertEqual(p.globalMonitor, PointerHookPlan.idle.globalMonitor)
        XCTAssertEqual(p.localMonitor, PointerHookPlan.idle.localMonitor)
    }

    func testDragMonitoringIsOffByDefaultAndNeedsSubscribers() {
        let m = PointerMonitor.shared
        XCTAssertFalse(m.isInstalled)
        XCTAssertFalse(m.isDragMonitoring)
        XCTAssertEqual(m.plan, .idle)
        m.beginDragMonitoring() // nobody subscribed: nothing to monitor for
        XCTAssertFalse(m.isDragMonitoring)
        XCTAssertFalse(m.isInstalled)
        m.endDragMonitoring()
        m.endDragMonitoring() // idempotent
        XCTAssertFalse(m.isDragMonitoring)
        XCTAssertEqual(m.plan, .idle)
    }

    func testIdleAndDragHooksExcludeRightMouse() {
        let right: NSEvent.EventTypeMask = [.rightMouseDown, .rightMouseDragged, .rightMouseUp]
        for p in [PointerHookPlan.idle, .dragging] {
            XCTAssertTrue(p.globalMonitor.intersection(right).isEmpty)
            XCTAssertTrue(p.localMonitor.intersection(right).isEmpty)
            XCTAssertTrue(p.dragLocalMonitor.intersection(right).isEmpty)
            XCTAssertFalse(p.sessionTap.contains(.rightMouseDown))
            XCTAssertFalse(p.sessionTap.contains(.rightMouseUp))
        }
    }
}
