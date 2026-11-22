import XCTest
@testable import NewborgCore

/// Enablement is owned by AppSettings; Window Menu must honour it via start/stop (tested at AppModel level by contract).
@MainActor
final class WindowMenuEnablementTests: XCTestCase {
    func testWindowMenuDefaultsOn() {
        let s = AppSettings()
        XCTAssertTrue(s.isEnabled("windowMenu"))
    }

    func testWindowMenuCanBeDisabledAndReenabled() {
        var s = AppSettings()
        s.enabledModules["windowMenu"] = false
        XCTAssertFalse(s.isEnabled("windowMenu"))
        s.enabledModules["windowMenu"] = true
        XCTAssertTrue(s.isEnabled("windowMenu"))
    }
}
