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

    // Compatibility is pixel size only (docs/snap-grid-format.md): scaling and rotation may differ.
    func testDifferentScalingIsCopyCompatible() {
        XCTAssertTrue(key().isCopyCompatible(with: key(pt: (2560, 1440))))
        XCTAssertNil(key().copyIncompatibilityReason(to: key(pt: (1920, 1080))))
    }

    func testSamePixelSizeDifferentRotationLabelIsCopyCompatible() {
        XCTAssertTrue(key().isCopyCompatible(with: key(rot: 180)))
    }

    func testPortraitIsNotCopyCompatibleWithLandscape() {
        // Rotated 90°: the oriented pixel size is 2160 × 3840, so it differs.
        XCTAssertFalse(key().isCopyCompatible(with: key(px: (2160, 3840), pt: (2160, 3840), rot: 90)))
    }

    func testPixelMismatchIsRefusedWithSpecSentence() {
        let lg = key(9, 9, px: (2560, 1440), pt: (2560, 1440))
        XCTAssertFalse(key().isCopyCompatible(with: lg))
        XCTAssertEqual(key().copyRefusal(to: lg, targetName: "LG HDR 4K"),
                       "This grid is for a 3840 × 2160 px screen, but “LG HDR 4K” is 2560 × 1440 px. A grid can only be copied to a screen with the same pixel size.")
        XCTAssertEqual(key().copyIncompatibilityReason(to: lg), "Different pixel size: 3840 × 2160 vs 2560 × 1440 px")
        XCTAssertNil(key().copyRefusal(to: key(7, 8, pt: (1920, 1080)), targetName: "Other"))
    }

    func testPixelSizeLabel() {
        XCTAssertEqual(key(pt: (1920, 1080)).pixelSizeLabel, "3840 × 2160 px")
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
