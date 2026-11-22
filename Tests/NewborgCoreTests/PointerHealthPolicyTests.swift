import XCTest
@testable import NewborgCore

/// The idle watchdog reinstalls the monitors only when the system saw modifier changes we did not.
@MainActor
final class PointerHealthPolicyTests: XCTestCase {
    let never: TimeInterval = .greatestFiniteMagnitude

    private func check(now: TimeInterval = 100, ourFlags: TimeInterval? = nil, sinceFlags: TimeInterval? = nil,
                       installedAt: TimeInterval = 0) -> PointerHealthPolicy.Reason? {
        PointerHealthPolicy.needsReinstall(now: now, ourLastFlags: ourFlags, systemSinceFlags: sinceFlags ?? never,
                                           installedAt: installedAt)
    }

    func testHealthyWhenWeSawTheSameEvents() {
        XCTAssertNil(check(ourFlags: 90, sinceFlags: 10))
        XCTAssertNil(check()) // nothing happened anywhere
    }

    func testMissedFlagsIsDeaf() {
        XCTAssertEqual(check(ourFlags: 40, sinceFlags: 3), .deafFlags)
        XCTAssertEqual(check(sinceFlags: 3), .deafFlags)
    }

    func testIgnoresEventsBeforeInstall() {
        XCTAssertNil(check(sinceFlags: 5, installedAt: 96))
        XCTAssertEqual(check(sinceFlags: 5, installedAt: 94), .deafFlags)
    }

    func testSmallClockSkewTolerated() {
        XCTAssertNil(check(ourFlags: 95, sinceFlags: 4.2))
        XCTAssertEqual(check(ourFlags: 95, sinceFlags: 3.5), .deafFlags)
    }

    func testVeryRecentEventsMayStillBeInDelivery() {
        XCTAssertNil(check(ourFlags: 50, sinceFlags: 0.2))
    }

    func testInvalidSinceValuesIgnored() {
        XCTAssertNil(check(sinceFlags: .nan))
        XCTAssertNil(check(sinceFlags: .infinity))
        XCTAssertNil(check(sinceFlags: -1))
    }
}
