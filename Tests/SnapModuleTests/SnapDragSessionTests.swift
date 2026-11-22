import CoreGraphics
import XCTest
@testable import SnapModule

/// 0.1.10 bug: a cancel (mouse-up) while an AX read was in flight left `readInFlight` set forever,
/// so Shift-drag never confirmed again until restart.
@MainActor
final class SnapDragSessionTests: XCTestCase {
    /// A session with the window resolved, ready to read.
    private func tracking(at now: TimeInterval = 10) -> SnapDragSession {
        var s = SnapDragSession()
        let gen = s.begin(now: now)
        XCTAssertTrue(s.windowResolved(gen: gen))
        XCTAssertEqual(s.phase, .tracking)
        return s
    }

    func testCancelDuringReadDoesNotBlockNextDrag() {
        var s = tracking()
        let t = s.shouldStartRead(now: 10.1)!
        s.cancel() // quick mouse-up before the read returns
        XCTAssertNil(s.inFlight)
        XCTAssertEqual(s.readCompleted(ticket: t, outcome: .moved), .ignored) // stale generation
        XCTAssertNil(s.inFlight)
        XCTAssertEqual(s.phase, .idle)

        let gen = s.begin(now: 10.2)
        XCTAssertTrue(s.windowResolved(gen: gen))
        let t2 = s.shouldStartRead(now: 10.3)
        XCTAssertNotNil(t2)
        XCTAssertEqual(s.readCompleted(ticket: t2!, outcome: .moved), .confirm)
        XCTAssertTrue(s.isConfirmed)
    }

    func testStaleCompletionAfterNewReadStartedKeepsNewReadInFlight() {
        var s = tracking()
        let old = s.shouldStartRead(now: 10.1)!
        s.cancel()
        let gen = s.begin(now: 10.2)
        _ = s.windowResolved(gen: gen)
        let current = s.shouldStartRead(now: 10.3)!
        XCTAssertEqual(s.readCompleted(ticket: old, outcome: .moved), .ignored)
        XCTAssertEqual(s.inFlight, current)
        XCTAssertNil(s.shouldStartRead(now: 10.4)) // still waiting for `current`
    }

    func testLateWindowResolutionForCancelledPressIsRejected() {
        var s = SnapDragSession()
        let gen = s.begin(now: 1)
        s.cancel()
        XCTAssertFalse(s.windowResolved(gen: gen))
        XCTAssertEqual(s.phase, .idle)
        XCTAssertNil(s.shouldStartRead(now: 2))
    }

    func testReadInFlightBlocksUntilTimeoutThenIsLost() {
        var s = tracking()
        let t = s.shouldStartRead(now: 10.1)!
        XCTAssertFalse(t.replacesLostRead)
        XCTAssertNil(s.shouldStartRead(now: 10.5))
        XCTAssertNil(s.shouldStartRead(now: 10.1 + SnapDragSession.readTimeout - 0.01))
        let t2 = s.shouldStartRead(now: 10.1 + SnapDragSession.readTimeout + 0.01)
        XCTAssertNotNil(t2)
        XCTAssertTrue(t2!.replacesLostRead)
        // The lost read finally answers: it no longer owns the slot but its data is still valid.
        XCTAssertEqual(s.readCompleted(ticket: t, outcome: .unchanged), .none)
        XCTAssertEqual(s.inFlight, t2)
        XCTAssertEqual(s.readCompleted(ticket: t2!, outcome: .unchanged), .none)
        XCTAssertNil(s.inFlight)
    }

    func testThrottle() {
        var s = tracking()
        let t = s.shouldStartRead(now: 10)!
        XCTAssertEqual(s.readCompleted(ticket: t, outcome: .unchanged), .none)
        XCTAssertNil(s.shouldStartRead(now: 10.02))
        XCTAssertNotNil(s.shouldStartRead(now: 10.04))
    }

    func testNoReadUnlessTracking() {
        var s = SnapDragSession()
        XCTAssertNil(s.shouldStartRead(now: 1)) // idle
        _ = s.begin(now: 1)
        XCTAssertNil(s.shouldStartRead(now: 2)) // window pending
    }

    func testResizeDropsWindow() {
        var s = tracking()
        let t = s.shouldStartRead(now: 10.1)!
        XCTAssertEqual(s.readCompleted(ticket: t, outcome: .resized), .dropWindow)
        XCTAssertEqual(s.phase, .idle)
        XCTAssertNil(s.inFlight)
        XCTAssertNil(s.shouldStartRead(now: 11))
    }

    func testConfirmPath() {
        var s = tracking()
        let t1 = s.shouldStartRead(now: 10.1)!
        XCTAssertEqual(s.readCompleted(ticket: t1, outcome: .unchanged), .none)
        XCTAssertFalse(s.isConfirmed)
        let t2 = s.shouldStartRead(now: 10.2)!
        XCTAssertEqual(s.readCompleted(ticket: t2, outcome: .moved), .confirm)
        XCTAssertTrue(s.isConfirmed)
        XCTAssertNil(s.shouldStartRead(now: 10.3)) // no more reads once confirmed
        s.cancel()
        XCTAssertFalse(s.isConfirmed)
    }

    func testFailedReadCancels() {
        var s = tracking()
        let gen = s.generation
        let t = s.shouldStartRead(now: 10.1)!
        XCTAssertEqual(s.readCompleted(ticket: t, outcome: .failed), .cancel)
        XCTAssertEqual(s.phase, .idle)
        XCTAssertGreaterThan(s.generation, gen)
    }

    func testOutcomeClassification() {
        let start = CGRect(x: 10, y: 10, width: 300, height: 200)
        XCTAssertEqual(SnapDragSession.outcome(start: start, current: nil), .failed)
        XCTAssertEqual(SnapDragSession.outcome(start: start, current: start), .unchanged)
        XCTAssertEqual(SnapDragSession.outcome(start: start, current: start.offsetBy(dx: 5, dy: 0)), .moved)
        XCTAssertEqual(SnapDragSession.outcome(start: start, current: CGRect(x: 10, y: 10, width: 310, height: 200)),
                       .resized)
    }

    func testStuckWhenButtonUpAfterGrace() {
        var s = tracking(at: 10)
        XCTAssertFalse(s.isStuck(now: 11, leftButtonDown: false)) // mouse-up may still be queued
        XCTAssertTrue(s.isStuck(now: 10 + SnapDragSession.buttonUpGrace + 0.1, leftButtonDown: false))
        XCTAssertEqual(s.stuckReason(now: 13, leftButtonDown: false), .noButton)
        XCTAssertFalse(s.isStuck(now: 13, leftButtonDown: true))
        s.noteActivity(now: 12.5)
        XCTAssertFalse(s.isStuck(now: 13, leftButtonDown: false)) // drag events still flowing
    }

    func testStuckWhenTooOld() {
        let s = tracking(at: 10)
        XCTAssertFalse(s.isStuck(now: 10 + SnapDragSession.maxSessionAge - 1, leftButtonDown: true))
        XCTAssertEqual(s.stuckReason(now: 10 + SnapDragSession.maxSessionAge + 1, leftButtonDown: true), .timeout)
    }

    func testPendingWindowCanBeStuck() {
        var s = SnapDragSession()
        _ = s.begin(now: 10)
        XCTAssertEqual(s.stuckReason(now: 20, leftButtonDown: false), .noButton)
    }

    func testIdleIsNeverStuck() {
        var s = SnapDragSession()
        XCTAssertFalse(s.isStuck(now: 1_000, leftButtonDown: false))
        _ = s.begin(now: 0)
        s.cancel()
        XCTAssertFalse(s.isStuck(now: 1_000, leftButtonDown: false))
        XCTAssertFalse(s.isStuck(now: 1_000, leftButtonDown: true))
    }
}
