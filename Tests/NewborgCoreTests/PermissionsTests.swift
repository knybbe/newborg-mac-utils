import XCTest
@testable import NewborgCore

final class PermissionsTests: XCTestCase {
    func testAccessibilityBundleIdMatchesInfoPlist() {
        XCTAssertEqual(Permissions.accessibilityBundleId, "fi.iki.kny.NewborgMacUtils")
    }
}
