import Foundation

/// Identifies which saved Snap layouts apply to a screen. Deliberately excludes serial numbers,
/// UUIDs, cables and ports so the same monitor model in the same mode shares layouts at home,
/// at the office and at the cabin.
public struct DisplayLayoutKey: Codable, Hashable, Sendable {
    public var vendorId: UInt32
    public var productId: UInt32
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var logicalWidth: Int
    public var logicalHeight: Int
    public var rotationDegrees: Int

    public init(vendorId: UInt32, productId: UInt32, pixelWidth: Int, pixelHeight: Int,
                logicalWidth: Int, logicalHeight: Int, rotationDegrees: Int) {
        self.vendorId = vendorId
        self.productId = productId
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.logicalWidth = logicalWidth
        self.logicalHeight = logicalHeight
        self.rotationDegrees = rotationDegrees
    }

    /// Layouts (grids) may be copied only between screens with the same oriented pixel size
    /// (docs/snap-grid-format.md). Logical size, scaling, rotation label and vendor/model may differ.
    public func isCopyCompatible(with other: DisplayLayoutKey) -> Bool {
        pixelWidth == other.pixelWidth && pixelHeight == other.pixelHeight
    }

    /// Why a copy is not allowed, as a short phrase for a list line, or nil when it is allowed.
    public func copyIncompatibilityReason(to other: DisplayLayoutKey) -> String? {
        if isCopyCompatible(with: other) { return nil }
        return "Different pixel size: \(pixelWidth) × \(pixelHeight) vs \(other.pixelWidth) × \(other.pixelHeight) px"
    }

    /// The full refusal sentence of the cross-platform spec, or nil when the copy is allowed.
    public func copyRefusal(to other: DisplayLayoutKey, targetName: String) -> String? {
        if isCopyCompatible(with: other) { return nil }
        return Self.pixelSizeMismatchMessage(sourceWidth: pixelWidth, sourceHeight: pixelHeight, targetName: targetName,
                                             targetWidth: other.pixelWidth, targetHeight: other.pixelHeight)
    }

    /// `This grid is for a 3840 × 2160 px screen, but “LG HDR 4K” is 2560 × 1440 px. A grid can only be
    /// copied to a screen with the same pixel size.`
    public static func pixelSizeMismatchMessage(sourceWidth: Int, sourceHeight: Int, targetName: String,
                                                targetWidth: Int, targetHeight: Int) -> String {
        "This grid is for a \(sourceWidth) × \(sourceHeight) px screen, but “\(targetName)” is \(targetWidth) × \(targetHeight) px. A grid can only be copied to a screen with the same pixel size."
    }

    /// `3840 × 2160 px` (oriented physical pixels only).
    public var pixelSizeLabel: String { "\(pixelWidth) × \(pixelHeight) px" }

    /// Displays that report no model information must not silently share layouts.
    public var isUnknownModel: Bool { vendorId == 0 && productId == 0 }

    public var sizeLabel: String {
        if logicalWidth == pixelWidth && logicalHeight == pixelHeight {
            return "\(pixelWidth) × \(pixelHeight) px"
        }
        return "\(pixelWidth) × \(pixelHeight) px · looks like \(logicalWidth) × \(logicalHeight)"
    }
}
