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

    /// Layouts may be copied only between screens with the same oriented pixel canvas,
    /// logical mode size and rotation. Vendor/model may differ.
    public func isCopyCompatible(with other: DisplayLayoutKey) -> Bool {
        pixelWidth == other.pixelWidth && pixelHeight == other.pixelHeight &&
        logicalWidth == other.logicalWidth && logicalHeight == other.logicalHeight &&
        rotationDegrees == other.rotationDegrees
    }

    /// Why a copy is not allowed, in plain words, or nil when it is allowed.
    public func copyIncompatibilityReason(to other: DisplayLayoutKey) -> String? {
        if pixelWidth != other.pixelWidth || pixelHeight != other.pixelHeight {
            return "Different size: \(pixelWidth) × \(pixelHeight) vs \(other.pixelWidth) × \(other.pixelHeight) px"
        }
        if logicalWidth != other.logicalWidth || logicalHeight != other.logicalHeight {
            return "Different scaling: looks like \(logicalWidth) × \(logicalHeight) vs \(other.logicalWidth) × \(other.logicalHeight)"
        }
        if rotationDegrees != other.rotationDegrees { return "Different rotation" }
        return nil
    }

    /// Displays that report no model information must not silently share layouts.
    public var isUnknownModel: Bool { vendorId == 0 && productId == 0 }

    public var sizeLabel: String {
        if logicalWidth == pixelWidth && logicalHeight == pixelHeight {
            return "\(pixelWidth) × \(pixelHeight) px"
        }
        return "\(pixelWidth) × \(pixelHeight) px · looks like \(logicalWidth) × \(logicalHeight)"
    }
}
