import CoreGraphics
import Foundation

/// An integer point in a display's pixel canvas (top-left origin).
public struct PixelPoint: Hashable, Codable, Sendable {
    public var x: Int
    public var y: Int
    public init(x: Int, y: Int) { self.x = x; self.y = y }
}

/// An integer rectangle in a display's pixel canvas (top-left origin, y grows downward).
/// Snap layouts are stored only in these units — never as proportions.
public struct PixelRect: Hashable, Codable, Sendable, CustomStringConvertible {
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }

    public init(minX: Int, minY: Int, maxX: Int, maxY: Int) {
        self.init(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    public var minX: Int { x }
    public var minY: Int { y }
    public var maxX: Int { x + width }
    public var maxY: Int { y + height }
    public var area: Int { width * height }
    public var isPositive: Bool { width > 0 && height > 0 }
    public var center: PixelPoint { PixelPoint(x: x + width / 2, y: y + height / 2) }

    /// Strict interior overlap; rectangles that only touch along an edge do not intersect.
    public func intersects(_ o: PixelRect) -> Bool {
        minX < o.maxX && o.minX < maxX && minY < o.maxY && o.minY < maxY
    }

    public func contains(_ p: PixelPoint) -> Bool {
        p.x >= minX && p.x < maxX && p.y >= minY && p.y < maxY
    }

    public func contains(_ r: PixelRect) -> Bool {
        r.minX >= minX && r.maxX <= maxX && r.minY >= minY && r.maxY <= maxY
    }

    public func union(_ o: PixelRect) -> PixelRect {
        PixelRect(minX: min(minX, o.minX), minY: min(minY, o.minY), maxX: max(maxX, o.maxX), maxY: max(maxY, o.maxY))
    }

    public func insetBy(_ d: Int) -> PixelRect {
        PixelRect(x: x - d, y: y - d, width: width + 2 * d, height: height + 2 * d)
    }

    /// Squared distance from a point to this rectangle (0 when inside).
    public func distanceSquared(to p: PixelPoint) -> Int {
        let dx = p.x < minX ? minX - p.x : (p.x >= maxX ? p.x - (maxX - 1) : 0)
        let dy = p.y < minY ? minY - p.y : (p.y >= maxY ? p.y - (maxY - 1) : 0)
        return dx * dx + dy * dy
    }

    public var description: String { "\(width) × \(height) at \(x), \(y)" }
}

public enum Axis: Sendable { case horizontal, vertical }

/// Converts between one display's pixel canvas and global logical (AX/CG, top-left) coordinates.
/// Each display has its own factors — there is no global Retina scale.
public struct DisplayGeometry: Equatable, Sendable {
    public var pixelWidth: Int
    public var pixelHeight: Int
    /// Display bounds in global logical coordinates, top-left origin (as `CGDisplayBounds`).
    public var logicalFrame: CGRect
    /// Usable desktop area (menu bar and Dock excluded) in the same coordinates.
    public var usableLogicalFrame: CGRect

    public init(pixelWidth: Int, pixelHeight: Int, logicalFrame: CGRect, usableLogicalFrame: CGRect) {
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.logicalFrame = logicalFrame
        self.usableLogicalFrame = usableLogicalFrame
    }

    public var pixelsPerPointX: CGFloat { CGFloat(pixelWidth) / max(logicalFrame.width, 1) }
    public var pixelsPerPointY: CGFloat { CGFloat(pixelHeight) / max(logicalFrame.height, 1) }

    /// Edges are converted independently so that shared pixel edges map to identical logical edges.
    public func globalRect(for r: PixelRect) -> CGRect {
        let minX = edgeX(r.minX), maxX = edgeX(r.maxX)
        let minY = edgeY(r.minY), maxY = edgeY(r.maxY)
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private func edgeX(_ px: Int) -> CGFloat {
        logicalFrame.minX + (CGFloat(px) / pixelsPerPointX).rounded()
    }

    private func edgeY(_ px: Int) -> CGFloat {
        logicalFrame.minY + (CGFloat(px) / pixelsPerPointY).rounded()
    }

    public func pixelPoint(for p: CGPoint) -> PixelPoint {
        PixelPoint(x: Int(((p.x - logicalFrame.minX) * pixelsPerPointX).rounded(.down)),
                   y: Int(((p.y - logicalFrame.minY) * pixelsPerPointY).rounded(.down)))
    }

    public func pixelRect(for r: CGRect) -> PixelRect {
        let minX = Int(((r.minX - logicalFrame.minX) * pixelsPerPointX).rounded())
        let maxX = Int(((r.maxX - logicalFrame.minX) * pixelsPerPointX).rounded())
        let minY = Int(((r.minY - logicalFrame.minY) * pixelsPerPointY).rounded())
        let maxY = Int(((r.maxY - logicalFrame.minY) * pixelsPerPointY).rounded())
        return PixelRect(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
    }

    public var usablePixelRect: PixelRect { pixelRect(for: usableLogicalFrame) }
    public var fullPixelRect: PixelRect { PixelRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight) }

    /// Converts a UI distance in logical points to pixels on this display.
    public func pixels(forPoints pt: CGFloat, axis: Axis = .horizontal) -> Int {
        Int((pt * (axis == .horizontal ? pixelsPerPointX : pixelsPerPointY)).rounded())
    }
}
