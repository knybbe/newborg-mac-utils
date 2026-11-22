import XCTest
@testable import NewborgCore

@MainActor
final class SystemSurfaceTests: XCTestCase {
    func testKnownOverlayBundleIdentifiersAreIgnored() {
        XCTAssertTrue(SystemSurface.isIgnored(bundleIdentifier: "com.apple.apps.launcher"))
        XCTAssertTrue(SystemSurface.isIgnored(bundleIdentifier: "com.apple.dock"))
        XCTAssertTrue(SystemSurface.isIgnored(bundleIdentifier: "com.apple.Spotlight"))
        XCTAssertTrue(SystemSurface.isIgnored(bundleIdentifier: "com.apple.WindowManager"))
        XCTAssertTrue(SystemSurface.isIgnored(bundleIdentifier: "com.apple.notificationcenterui"))
        XCTAssertTrue(SystemSurface.isIgnored(bundleIdentifier: "com.apple.controlcenter"))
        XCTAssertTrue(SystemSurface.isIgnored(bundleIdentifier: "com.apple.loginwindow"))
        XCTAssertTrue(SystemSurface.isIgnored(bundleIdentifier: "com.apple.launchpad"))
        XCTAssertTrue(SystemSurface.isIgnored(bundleIdentifier: "com.apple.launchpad.launcher"))
        XCTAssertTrue(SystemSurface.isIgnored(bundleIdentifier: "com.apple.UserNotificationCenter"))
        XCTAssertTrue(SystemSurface.isIgnored(bundleIdentifier: "com.apple.systemuiserver"))
        XCTAssertTrue(SystemSurface.isIgnored(bundleIdentifier: "com.apple.OSDUIHelper"))
        XCTAssertTrue(SystemSurface.isIgnored(bundleIdentifier: "com.apple.siri"))
        XCTAssertTrue(SystemSurface.isIgnored(bundleIdentifier: "com.apple.Siri"))
    }

    func testOrdinaryAppBundlesAreNotIgnored() {
        XCTAssertFalse(SystemSurface.isIgnored(bundleIdentifier: nil))
        XCTAssertFalse(SystemSurface.isIgnored(bundleIdentifier: ""))
        XCTAssertFalse(SystemSurface.isIgnored(bundleIdentifier: "com.apple.Safari"))
        XCTAssertFalse(SystemSurface.isIgnored(bundleIdentifier: "com.apple.finder"))
        XCTAssertFalse(SystemSurface.isIgnored(bundleIdentifier: "com.microsoft.edgemac"))
        XCTAssertFalse(SystemSurface.isIgnored(bundleIdentifier: "fi.iki.kny.NewborgMacUtils"))
        XCTAssertFalse(SystemSurface.isIgnored(bundleIdentifier: "com.apple.mail"))
        XCTAssertFalse(SystemSurface.isIgnored(bundleIdentifier: "com.apple.TextEdit"))
    }

    func testShouldIgnoreSystemBundleRegardlessOfWindowLevel() {
        XCTAssertTrue(SystemSurface.shouldIgnore(bundleIdentifier: "com.apple.apps.launcher", windowLevel: 0))
        XCTAssertTrue(SystemSurface.shouldIgnore(bundleIdentifier: "com.apple.dock", windowLevel: 20))
        XCTAssertTrue(SystemSurface.shouldIgnore(bundleIdentifier: "com.apple.dock", windowLevel: nil))
    }

    func testShouldIgnoreNonNormalWindowLevelsEvenForOrdinaryApps() {
        XCTAssertFalse(SystemSurface.shouldIgnore(bundleIdentifier: "com.apple.Safari", windowLevel: nil))
        XCTAssertFalse(SystemSurface.shouldIgnore(bundleIdentifier: "com.apple.Safari", windowLevel: 0))
        XCTAssertTrue(SystemSurface.shouldIgnore(bundleIdentifier: "com.apple.Safari", windowLevel: 3))
        XCTAssertTrue(SystemSurface.shouldIgnore(bundleIdentifier: "com.apple.Safari", windowLevel: 25))
        XCTAssertTrue(SystemSurface.shouldIgnore(bundleIdentifier: "com.apple.Safari", windowLevel: -1))
    }

    func testNormalWindowLevelIsZero() {
        XCTAssertEqual(SystemSurface.normalWindowLevel, 0)
        XCTAssertTrue(SystemSurface.isNormalWindowLevel(0))
        XCTAssertFalse(SystemSurface.isNormalWindowLevel(1))
        XCTAssertFalse(SystemSurface.isNormalWindowLevel(-2147483603))
    }

    func testLikelyOverlayRequiresSystemBundleElevatedLevelAndSize() {
        // The Apps grid: full-screen, elevated, system process.
        XCTAssertTrue(SystemSurface.isLikelyOverlayWindow(
            bundleIdentifier: "com.apple.apps.launcher", windowLevel: 20, width: 1512, height: 982))
        XCTAssertTrue(SystemSurface.isLikelyOverlayWindow(
            bundleIdentifier: "com.apple.dock", windowLevel: 27, width: 3840, height: 2160))
        XCTAssertTrue(SystemSurface.isLikelyOverlayWindow(
            bundleIdentifier: "com.apple.Spotlight", windowLevel: 23, width: 924, height: 802))

        // Control Centre menu-bar extras: high layer, but tiny — must not hide the strip.
        XCTAssertFalse(SystemSurface.isLikelyOverlayWindow(
            bundleIdentifier: "com.apple.controlcenter", windowLevel: 25, width: 38, height: 33))
        XCTAssertFalse(SystemSurface.isLikelyOverlayWindow(
            bundleIdentifier: "com.apple.controlcenter", windowLevel: 25, width: 147, height: 33))

        // Normal app window at level 0, even if large.
        XCTAssertFalse(SystemSurface.isLikelyOverlayWindow(
            bundleIdentifier: "com.microsoft.edgemac", windowLevel: 0, width: 1520, height: 1020))

        // System process at normal level (if any) is not an overlay surface.
        XCTAssertFalse(SystemSurface.isLikelyOverlayWindow(
            bundleIdentifier: "com.apple.dock", windowLevel: 0, width: 800, height: 600))

        // Desktop / wallpaper layers are negative; not a session overlay.
        XCTAssertFalse(SystemSurface.isLikelyOverlayWindow(
            bundleIdentifier: "com.apple.notificationcenterui", windowLevel: -2147483601, width: 360, height: 180))

        // Just under the size floor.
        XCTAssertFalse(SystemSurface.isLikelyOverlayWindow(
            bundleIdentifier: "com.apple.dock", windowLevel: 20, width: 399, height: 300))
        XCTAssertFalse(SystemSurface.isLikelyOverlayWindow(
            bundleIdentifier: "com.apple.dock", windowLevel: 20, width: 400, height: 299))
        XCTAssertFalse(SystemSurface.isLikelyOverlayWindow(
            bundleIdentifier: nil, windowLevel: 20, width: 800, height: 600))
    }

    func testLoginwindowShieldsAreNotSessionOverlays() {
        // Always present on-screen at layer ~2000 even when a normal app is frontmost.
        // Counting these as overlays made Screenshot resize lose its target in 0.1.8.
        XCTAssertTrue(SystemSurface.isIgnored(bundleIdentifier: "com.apple.loginwindow"))
        XCTAssertFalse(SystemSurface.isSessionOverlay(bundleIdentifier: "com.apple.loginwindow"))
        XCTAssertFalse(SystemSurface.isLikelyOverlayWindow(
            bundleIdentifier: "com.apple.loginwindow", windowLevel: 2000, width: 3840, height: 2160, alpha: 1))
        XCTAssertFalse(SystemSurface.isLikelyOverlayWindow(
            bundleIdentifier: "com.apple.loginwindow", windowLevel: 2001, width: 30000, height: 30000, alpha: 1))
        XCTAssertFalse(SystemSurface.isLikelyOverlayWindow(
            bundleIdentifier: "com.apple.UserNotificationCenter", windowLevel: 8, width: 800, height: 600, alpha: 1))
        XCTAssertFalse(SystemSurface.isLikelyOverlayWindow(
            bundleIdentifier: "com.apple.systemuiserver", windowLevel: 25, width: 800, height: 600, alpha: 1))
        XCTAssertFalse(SystemSurface.isLikelyOverlayWindow(
            bundleIdentifier: "com.apple.OSDUIHelper", windowLevel: 25, width: 800, height: 600, alpha: 1))
    }

    func testInvisibleSpotlightWindowIsNotASessionOverlay() {
        // Dismissed Spotlight remains in CGWindowList(.optionOnScreenOnly) at alpha 0.
        XCTAssertTrue(SystemSurface.isSessionOverlay(bundleIdentifier: "com.apple.Spotlight"))
        XCTAssertFalse(SystemSurface.isLikelyOverlayWindow(
            bundleIdentifier: "com.apple.Spotlight", windowLevel: 23, width: 924, height: 802, alpha: 0))
        XCTAssertFalse(SystemSurface.isLikelyOverlayWindow(
            bundleIdentifier: "com.apple.Spotlight", windowLevel: 23, width: 924, height: 802, alpha: 0.009))
        XCTAssertTrue(SystemSurface.isLikelyOverlayWindow(
            bundleIdentifier: "com.apple.Spotlight", windowLevel: 23, width: 924, height: 802, alpha: 1))
        XCTAssertTrue(SystemSurface.isLikelyOverlayWindow(
            bundleIdentifier: "com.apple.apps.launcher", windowLevel: 20, width: 1512, height: 982, alpha: 1))
    }

    func testSessionOverlaySetIsASubsetOfIgnoredBundles() {
        XCTAssertTrue(SystemSurface.sessionOverlayBundleIdentifiers.isSubset(of: SystemSurface.bundleIdentifiers))
        XCTAssertFalse(SystemSurface.sessionOverlayBundleIdentifiers.contains("com.apple.loginwindow"))
    }
}
