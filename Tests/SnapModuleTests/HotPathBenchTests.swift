import XCTest
import NewborgCore
@testable import SnapModule

/// Snap-drag hot paths (per mouse-move), skipped unless `NMU_BENCH=1`. See NewborgCoreTests.
@MainActor
final class SnapHotPathBenchTests: XCTestCase {
    private func best(_ ops: Int, _ body: () -> Void) -> Double {
        var b = Double.infinity
        for _ in 0..<5 {
            let t0 = DispatchTime.now().uptimeNanoseconds
            body()
            b = min(b, Double(DispatchTime.now().uptimeNanoseconds - t0) / Double(ops))
        }
        return b
    }

    func testBenchZoneSelectAndSession() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["NMU_BENCH"] == "1")
        let usable = PixelRect(x: 0, y: 0, width: 3024, height: 1890)
        var zones: [Zone] = []
        for r in 0..<3 { for c in 0..<3 {
            zones.append(Zone(id: "z\(r)\(c)", rect: PixelRect(x: c * 1008, y: r * 630, width: 1008, height: 630)))
        } }
        _ = usable
        let n = 500_000
        var hits = 0
        let selNs = best(n) {
            var s = ZoneSelector(band: 12, hysteresis: 3)
            for i in 0..<n {
                if s.select(at: PixelPoint(x: (i * 7) % 3024, y: (i * 3) % 1890), in: zones) != nil { hits += 1 }
            }
        }
        let m = 200_000
        var confirms = 0
        let sessNs = best(m) {
            var s = SnapDragSession()
            var now: TimeInterval = 10
            for _ in 0..<m {
                now += 0.01
                let gen = s.begin(now: now)
                _ = s.windowResolved(gen: gen)
                if let t = s.shouldStartRead(now: now + 0.001), s.readCompleted(ticket: t, outcome: .moved) == .confirm { confirms += 1 }
                s.cancel()
            }
        }
        XCTAssertGreaterThan(hits, 0)
        XCTAssertGreaterThan(confirms, 0)
        print("BENCH zone-select \(String(format: "%.1f", selNs))")
        print("BENCH drag-session-cycle \(String(format: "%.1f", sessNs))")
    }
}
