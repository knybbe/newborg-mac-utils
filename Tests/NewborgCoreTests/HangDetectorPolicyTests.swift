import Foundation
import XCTest
@testable import NewborgCore

@MainActor
final class HangDetectorPolicyTests: XCTestCase {
    func testThresholdEdgesOngoingBusy() {
        var policy = HangDetectorPolicy()
        XCTAssertEqual(policy.threshold, 2.0)

        // Just under 2 s -> no hang.
        XCTAssertEqual(policy.evaluate(busySince: 10.0, lastCompleted: nil, now: 11.999), [])
        // Exactly 2 s -> not strictly over threshold -> no hang.
        XCTAssertEqual(policy.evaluate(busySince: 10.0, lastCompleted: nil, now: 12.0), [])
        // Just over 2 s -> hang started with sample requested.
        let actions = policy.evaluate(busySince: 10.0, lastCompleted: nil, now: 12.001)
        XCTAssertEqual(actions.count, 1)
        if case .hangStarted(let duration, let sample) = actions.first {
            XCTAssertEqual(duration, 2.001, accuracy: 1e-9)
            XCTAssertTrue(sample)
        } else {
            XCTFail("Expected .hangStarted, got \(actions)")
        }
    }

    func testThresholdEdgesCompletedBetweenChecks() {
        var policy = HangDetectorPolicy()

        // Completed period just under 2 s -> ignored.
        XCTAssertEqual(
            policy.evaluate(busySince: nil, lastCompleted: .init(start: 10.0, end: 11.999), now: 12.5),
            []
        )
        // Completed period of exactly 2 s -> ignored (strict > threshold).
        XCTAssertEqual(
            policy.evaluate(busySince: nil, lastCompleted: .init(start: 20.0, end: 22.0), now: 22.5),
            []
        )
        // Completed period just over 2 s -> reported once as .hangEnded.
        let actions = policy.evaluate(busySince: nil, lastCompleted: .init(start: 30.0, end: 32.001), now: 32.5)
        XCTAssertEqual(actions.count, 1)
        if case .hangEnded(let duration) = actions.first {
            XCTAssertEqual(duration, 2.001, accuracy: 1e-9)
        } else {
            XCTFail("Expected .hangEnded, got \(actions)")
        }
        // Re-evaluating with the same lastCompleted does not duplicate the report.
        XCTAssertEqual(
            policy.evaluate(busySince: nil, lastCompleted: .init(start: 30.0, end: 32.001), now: 33.5),
            []
        )
    }

    func testSingleReportPerHangPlusRecoveryReport() {
        var policy = HangDetectorPolicy()

        // Busy starts at t = 100. Detected at t = 102.5 -> reported once.
        XCTAssertEqual(
            policy.evaluate(busySince: 100.0, lastCompleted: nil, now: 102.5),
            [.hangStarted(duration: 2.5, sample: true)]
        )
        // Subsequent checks during the same hang emit nothing.
        XCTAssertEqual(policy.evaluate(busySince: 100.0, lastCompleted: nil, now: 104.0), [])
        XCTAssertEqual(policy.evaluate(busySince: 100.0, lastCompleted: nil, now: 110.0), [])

        // Hang finishes at t = 111.2; recovery uses the exact completed interval duration (11.2 s).
        let recovered = policy.evaluate(
            busySince: nil,
            lastCompleted: .init(start: 100.0, end: 111.2),
            now: 112.0
        )
        XCTAssertEqual(recovered.count, 1)
        if case .hangEnded(let duration) = recovered.first {
            XCTAssertEqual(duration, 11.2, accuracy: 1e-9)
        } else {
            XCTFail("Expected .hangEnded, got \(recovered)")
        }

        // Next idle check with the same completed interval emits nothing.
        XCTAssertEqual(
            policy.evaluate(busySince: nil, lastCompleted: .init(start: 100.0, end: 111.2), now: 113.0),
            []
        )
    }

    func testRecoveryFallbackDurationWhenMainEntersNewBusyPeriod() {
        var policy = HangDetectorPolicy()

        // Hang 1 starts at 10, reported at 13.
        XCTAssertEqual(
            policy.evaluate(busySince: 10.0, lastCompleted: nil, now: 13.0),
            [.hangStarted(duration: 3.0, sample: true)]
        )

        // By next check at t = 25, main is already in a new hang starting at 20 (without lastCompleted for 10).
        // Hang 1 ends with fallback duration (25 - 10 = 15), and Hang 2 starts (25 - 20 = 5, sample rate-limited).
        let actions = policy.evaluate(busySince: 20.0, lastCompleted: nil, now: 25.0)
        XCTAssertEqual(actions, [
            .hangEnded(duration: 15.0),
            .hangStarted(duration: 5.0, sample: false),
        ])
    }

    func testStackSampleRateLimitOncePer30Minutes() {
        var policy = HangDetectorPolicy()
        XCTAssertEqual(policy.sampleCooldown, 30 * 60)

        // Hang 1 at t = 100, detected at t = 103 -> sample = true.
        XCTAssertEqual(
            policy.evaluate(busySince: 100.0, lastCompleted: nil, now: 103.0),
            [.hangStarted(duration: 3.0, sample: true)]
        )
        XCTAssertEqual(policy.lastSampleAt, 103.0)
        // Recover.
        XCTAssertEqual(
            policy.evaluate(busySince: nil, lastCompleted: .init(start: 100.0, end: 104.0), now: 105.0),
            [.hangEnded(duration: 4.0)]
        )

        // Hang 2 detected just under 30 min later (103 + 1800 - 0.125 = 1902.875) -> sample = false.
        let second = policy.evaluate(busySince: 1900.0, lastCompleted: nil, now: 1902.875)
        XCTAssertEqual(second.count, 1)
        if case .hangStarted(let duration, let sample) = second.first {
            XCTAssertEqual(duration, 2.875, accuracy: 1e-9)
            XCTAssertFalse(sample)
        } else {
            XCTFail("Expected .hangStarted(sample: false), got \(second)")
        }
        XCTAssertEqual(policy.lastSampleAt, 103.0)
        _ = policy.evaluate(busySince: nil, lastCompleted: .init(start: 1900.0, end: 1902.9375), now: 1902.9375)

        // Hang 3 detected exactly 30 min after lastSampleAt (103 + 1800 = 1903.0) -> sample = true.
        XCTAssertEqual(
            policy.evaluate(busySince: 1900.5, lastCompleted: nil, now: 1903.0),
            [.hangStarted(duration: 2.5, sample: true)]
        )
        XCTAssertEqual(policy.lastSampleAt, 1903.0)
    }

    func testNonFiniteInputsAndInvalidInitSanitized() {
        var sanitized = HangDetectorPolicy(threshold: -1, sampleCooldown: .nan)
        XCTAssertEqual(sanitized.threshold, 2.0)
        XCTAssertEqual(sanitized.sampleCooldown, 30 * 60)

        XCTAssertEqual(sanitized.evaluate(busySince: 0, lastCompleted: nil, now: .nan), [])
        XCTAssertEqual(sanitized.evaluate(busySince: 0, lastCompleted: nil, now: .infinity), [])
        XCTAssertEqual(sanitized.evaluate(busySince: .nan, lastCompleted: nil, now: 100), [])
        XCTAssertNil(sanitized.reportedStart)
        XCTAssertNil(sanitized.lastSampleAt)
    }

    func testHangSampleParserMainThreadAndTruncation() {
        let sample = """
        Call graph:
            100 Thread_1001 DispatchQueue_1: com.apple.main-thread  (serial)
            + 100 start
            +   100 main
            100 Thread_2002: worker
            + 100 workerMain
        """
        let mainSection = HangSampleParser.mainThreadSection(sample)
        XCTAssertEqual(mainSection, """
            100 Thread_1001 DispatchQueue_1: com.apple.main-thread  (serial)
            + 100 start
            +   100 main
        """)

        // Oversized multi-byte UTF-8 input truncates cleanly without splitting a code point.
        let huge = String(repeating: "🔥", count: (HangSampleParser.maxBytes / 4) + 100)
        let excerpt = HangSampleParser.excerpt(huge)
        XCTAssertTrue(excerpt.hasSuffix("\n…[truncated]"))
        XCTAssertLessThanOrEqual(Data(excerpt.utf8).count, HangSampleParser.maxBytes + Data("\n…[truncated]".utf8).count)
    }
}
