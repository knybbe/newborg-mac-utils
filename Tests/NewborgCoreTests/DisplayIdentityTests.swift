import XCTest
@testable import NewborgCore

@MainActor
final class DisplayIdentityTests: XCTestCase {
    func key(_ v: UInt32 = 1, _ p: UInt32 = 2, px: (Int, Int) = (3840, 2160), pt: (Int, Int) = (3840, 2160), rot: Int = 0) -> DisplayLayoutKey {
        DisplayLayoutKey(vendorId: v, productId: p, pixelWidth: px.0, pixelHeight: px.1,
                         logicalWidth: pt.0, logicalHeight: pt.1, rotationDegrees: rot)
    }

    func testSameModelSameModeIsSameKey() {
        XCTAssertEqual(key(), key())
    }

    func testDifferentScalingIsNotCopyCompatible() {
        XCTAssertFalse(key().isCopyCompatible(with: key(pt: (2560, 1440))))
    }

    func testDifferentRotationIsNotCopyCompatible() {
        XCTAssertFalse(key().isCopyCompatible(with: key(px: (2160, 3840), pt: (2160, 3840), rot: 90)))
    }

    func testOtherVendorSameCanvasIsCopyCompatible() {
        XCTAssertTrue(key(7, 8).isCopyCompatible(with: key()))
        XCTAssertNotEqual(key(7, 8), key())
    }

    func testUnknownModelNeedsAlias() {
        XCTAssertTrue(key(0, 0).isUnknownModel)
        XCTAssertFalse(key().isUnknownModel)
    }

    func testSizeLabel() {
        XCTAssertEqual(key(pt: (1920, 1080)).sizeLabel, "3840 × 2160 px · looks like 1920 × 1080")
    }
}
