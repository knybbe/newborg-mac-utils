import XCTest
@testable import ScreenshotModule

/// Screenshot resize math, skipped unless `NMU_BENCH=1`. See NewborgCoreTests.
@MainActor
final class ScreenshotHotPathBenchTests: XCTestCase {
    func testBenchFrameCalculator() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["NMU_BENCH"] == "1")
        let screen = CGRect(x: 0, y: 25, width: 1920, height: 1030)
        let n = 1_000_000
        var acc = 0.0
        var best = Double.infinity
        for _ in 0..<5 {
            let t0 = DispatchTime.now().uptimeNanoseconds
            for i in 0..<n {
                let r = WindowFrameCalculator.calculateAdjustedFrame(
                    currentFrame: CGRect(x: Double(i % 1800), y: 100, width: 600, height: 400),
                    targetSize: CGSize(width: 800, height: 600), aspectRatio: AspectRatio.ratio4x3,
                    screenVisibleRect: screen)
                acc += r.origin.x
            }
            best = min(best, Double(DispatchTime.now().uptimeNanoseconds - t0) / Double(n))
        }
        XCTAssertGreaterThan(acc, 0)
        print("BENCH frame-calc \(String(format: "%.1f", best))")
    }
}
