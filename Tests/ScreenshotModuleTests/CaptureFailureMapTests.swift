import XCTest
@testable import ScreenshotModule

@MainActor
final class CaptureFailureMapTests: XCTestCase {
    func testPermissionShapedNSErrorIsNeedsPermission() {
        let err = NSError(domain: "com.apple.ScreenCaptureKit.SCStreamErrorDomain", code: -3801,
                          userInfo: [NSLocalizedDescriptionKey: "The user declined the screen capture request"])
        XCTAssertEqual(CaptureFailureMap.fromScreenCaptureKit(err), .needsPermission)
    }

    func testEntitlementNSErrorIsNeedsPermission() {
        let err = NSError(domain: "com.apple.ScreenCaptureKit.SCStreamErrorDomain", code: -3803,
                          userInfo: [NSLocalizedDescriptionKey: "missing entitlements"])
        XCTAssertEqual(CaptureFailureMap.fromScreenCaptureKit(err), .needsPermission)
    }

    func testMissingWindowIsNoWindow() {
        let err = NSError(domain: "com.apple.ScreenCaptureKit.SCStreamErrorDomain", code: -3806,
                          userInfo: [NSLocalizedDescriptionKey: "The window is not available"])
        XCTAssertEqual(CaptureFailureMap.fromScreenCaptureKit(err), .noWindow)
    }

    func testPermissionWordingWithoutSCKDomain() {
        let err = NSError(domain: "NSCocoaErrorDomain", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "not authorized to capture the screen"])
        XCTAssertEqual(CaptureFailureMap.fromScreenCaptureKit(err), .needsPermission)
    }

    func testUnknownSCKErrorIsNotMapped() {
        let err = NSError(domain: "com.apple.ScreenCaptureKit.SCStreamErrorDomain", code: -3899,
                          userInfo: [NSLocalizedDescriptionKey: "internal failure"])
        XCTAssertNil(CaptureFailureMap.fromScreenCaptureKit(err))
    }

    func testCaptureErrorPassthrough() {
        XCTAssertEqual(CaptureFailureMap.fromScreenCaptureKit(CaptureError.protectedWindow), .protectedWindow)
    }
}
