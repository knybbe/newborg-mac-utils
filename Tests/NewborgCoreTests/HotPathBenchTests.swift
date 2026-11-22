import CoreGraphics
import XCTest
@testable import NewborgCore

/// Hot-path micro-benchmarks, skipped unless `NMU_BENCH=1` (run with `swift test -c release
/// -Xswiftc -enable-testing --filter Bench`). Prints `BENCH <name> <ns/op>` (best of 5).
@MainActor
final class HotPathBenchTests: XCTestCase {
    func testBenchPointerPipelineIngest() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["NMU_BENCH"] == "1")
        var delivered = 0
        let p = PointerEventPipeline(sink: { _ in delivered += 1 })
        let n = 1_000_000
        let ns = Bench.best(of: 5, ops: n) {
            var ts: UInt64 = 1
            for i in 0..<n {
                ts &+= 1
                let pt = CGPoint(x: Double(i & 1023), y: Double(i & 511))
                p.ingest(type: .leftMouseDragged, timestamp: ts, location: pt, flags: 0x20000, source: .tap)
                p.ingest(type: .leftMouseDragged, timestamp: ts, location: pt, flags: 0x20000, source: .global)
            }
        }
        XCTAssertGreaterThan(delivered, 0)
        print("BENCH pointer-ingest-pair \(String(format: "%.1f", ns))")
    }
}

enum Bench {
    /// Best (minimum) nanoseconds per op over `of` runs of `body`, which performs `ops` operations.
    static func best(of runs: Int, ops: Int, _ body: () -> Void) -> Double {
        var best = Double.infinity
        for _ in 0..<runs {
            let t0 = DispatchTime.now().uptimeNanoseconds
            body()
            best = min(best, Double(DispatchTime.now().uptimeNanoseconds - t0) / Double(ops))
        }
        return best
    }
}
