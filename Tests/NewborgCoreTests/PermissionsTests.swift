import XCTest
@testable import NewborgCore

@MainActor
final class PermissionsTests: XCTestCase {
    func testAccessibilityBundleIdMatchesInfoPlist() {
        XCTAssertEqual(Permissions.accessibilityBundleId, "fi.iki.kny.NewborgMacUtils")
        XCTAssertEqual(Permissions.accessibilityBundleId, DesignatedRequirement.bundleIdentifier)
    }

    func testTCCResetAllowsOnlyKnownServices() {
        XCTAssertEqual(Permissions.tccResetServices, ["Accessibility", "ScreenCapture"])
        // Must not invoke tccutil for an unknown service (would be too broad or a typo).
        XCTAssertFalse(Permissions.shared.resetTCC(service: "All"))
        XCTAssertFalse(Permissions.shared.resetTCC(service: ""))
        XCTAssertFalse(Permissions.shared.resetTCC(service: "Microphone"))
    }
}
