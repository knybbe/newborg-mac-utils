import XCTest
@testable import NewborgCore

@MainActor
final class AXFrameWritePlanTests: XCTestCase {
    // A bottom zone above the Dock; the window starts taller and at the top of the screen.
    let target = CGRect(x: 0, y: 500, width: 800, height: 400)

    func testOrderIsSizePositionSizePosition() {
        // Size first (shrink before moving into the shorter zone), size again after the move.
        XCTAssertEqual(AXFrameWritePlan.sequence, [.size, .position, .size, .position])
    }

    func testNeedsRetryOnlyWhenMoreThanOnePointOff() {
        XCTAssertFalse(AXFrameWritePlan.needsRetry(actual: target, target: target))
        XCTAssertFalse(AXFrameWritePlan.needsRetry(actual: target.offsetBy(dx: 1, dy: -1), target: target))
        XCTAssertFalse(AXFrameWritePlan.needsRetry(actual: CGRect(x: 0.5, y: 500.5, width: 801, height: 399), target: target))
        XCTAssertTrue(AXFrameWritePlan.needsRetry(actual: target.offsetBy(dx: 1.5, dy: 0), target: target))
        XCTAssertTrue(AXFrameWritePlan.needsRetry(actual: target.offsetBy(dx: 0, dy: 1.5), target: target))
        XCTAssertTrue(AXFrameWritePlan.needsRetry(actual: CGRect(x: 0, y: 500, width: 801.5, height: 400), target: target))
        XCTAssertTrue(AXFrameWritePlan.needsRetry(actual: CGRect(x: 0, y: 500, width: 800, height: 1000), target: target))
        XCTAssertFalse(AXFrameWritePlan.needsRetry(actual: nil, target: target))
    }

    func testAcceptedFrameWritesOnce() {
        var writes: [AXFrameWrite] = []
        let got = AXFrameWritePlan.apply(target: target, write: { writes.append($0) }, read: { self.target })
        XCTAssertEqual(writes, [.size, .position, .size, .position])
        XCTAssertEqual(got, target)
    }

    func testHeightNotShrunkRetriesSameSequenceOnce() {
        var writes: [AXFrameWrite] = []
        var reads = [CGRect(x: 0, y: 500, width: 800, height: 1000), target]
        let got = AXFrameWritePlan.apply(target: target, write: { writes.append($0) }, read: { reads.removeFirst() })
        XCTAssertEqual(writes, [.size, .position, .size, .position, .size, .position, .size, .position])
        XCTAssertEqual(got, target)
        XCTAssertTrue(reads.isEmpty)
    }

    func testAppMinimumSizeStopsAfterOneRetryAndReportsActual() {
        let limited = CGRect(x: 0, y: 500, width: 800, height: 600)
        var writes: [AXFrameWrite] = []
        var readCount = 0
        let got = AXFrameWritePlan.apply(target: target, write: { writes.append($0) }, read: { readCount += 1; return limited })
        XCTAssertEqual(writes.count, 8)
        XCTAssertEqual(readCount, 2)
        XCTAssertEqual(got, limited) // caller shows the "limits its size" toast from this
    }

    func testUnreadableFrameDoesNotRetry() {
        var writes: [AXFrameWrite] = []
        let got = AXFrameWritePlan.apply(target: target, write: { writes.append($0) }, read: { nil })
        XCTAssertEqual(writes.count, 4)
        XCTAssertNil(got)
    }

    func testLastWriteOfEveryPassIsPrecededBySize() {
        // The bug: position was the last write, so apps could restore size after it.
        var writes: [AXFrameWrite] = []
        _ = AXFrameWritePlan.apply(target: target, write: { writes.append($0) }, read: { .zero })
        for pass in stride(from: 0, to: writes.count, by: 4) {
            XCTAssertEqual(Array(writes[pass..<pass + 4].suffix(2)), [.size, .position])
            XCTAssertEqual(writes[pass], .size)
        }
    }
}
