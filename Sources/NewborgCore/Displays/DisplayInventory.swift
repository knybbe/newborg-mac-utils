import AppKit
import CoreGraphics

/// A screen as Newborg sees it: session display id, layout key and pixel/point geometry.
public struct DisplayInfo: Equatable, Sendable {
    public let displayId: CGDirectDisplayID
    public let name: String
    public let isBuiltin: Bool
    public let key: DisplayLayoutKey
    public let geometry: DisplayGeometry

    public init(displayId: CGDirectDisplayID, name: String, isBuiltin: Bool, key: DisplayLayoutKey, geometry: DisplayGeometry) {
        self.displayId = displayId
        self.name = name
        self.isBuiltin = isBuiltin
        self.key = key
        self.geometry = geometry
    }

    public static func == (l: DisplayInfo, r: DisplayInfo) -> Bool {
        l.displayId == r.displayId && l.key == r.key && l.geometry == r.geometry
    }
}

@MainActor
public enum DisplayInventory {
    public static func displayId(of screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    public static func screen(for id: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first { displayId(of: $0) == id }
    }

    /// Converts an AppKit (bottom-left, primary-screen-relative) rect to global top-left coordinates.
    public static func topLeft(_ r: NSRect) -> CGRect {
        let h = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height)
    }

    /// Converts a global top-left rect to AppKit coordinates.
    public static func appKit(_ r: CGRect) -> NSRect {
        let h = NSScreen.screens.first?.frame.height ?? 0
        return NSRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height)
    }

    public static func info(for screen: NSScreen) -> DisplayInfo? {
        guard let id = displayId(of: screen), let mode = CGDisplayCopyDisplayMode(id) else { return nil }
        let rotation = Int(CGDisplayRotation(id).rounded())
        var pw = mode.pixelWidth, ph = mode.pixelHeight, lw = mode.width, lh = mode.height
        if rotation == 90 || rotation == 270 { swap(&pw, &ph); swap(&lw, &lh) }
        let key = DisplayLayoutKey(vendorId: CGDisplayVendorNumber(id), productId: CGDisplayModelNumber(id),
                                   pixelWidth: pw, pixelHeight: ph, logicalWidth: lw, logicalHeight: lh, rotationDegrees: rotation)
        let geo = DisplayGeometry(pixelWidth: pw, pixelHeight: ph,
                                  logicalFrame: CGDisplayBounds(id),
                                  usableLogicalFrame: topLeft(screen.visibleFrame))
        return DisplayInfo(displayId: id, name: screen.localizedName, isBuiltin: CGDisplayIsBuiltin(id) != 0, key: key, geometry: geo)
    }

    public static func all() -> [DisplayInfo] { NSScreen.screens.compactMap(info(for:)) }

    /// The display containing a global top-left point (falls back to the nearest one).
    public static func display(containing p: CGPoint) -> DisplayInfo? {
        let infos = all()
        if let hit = infos.first(where: { $0.geometry.logicalFrame.contains(p) }) { return hit }
        return infos.min { a, b in
            dist(a.geometry.logicalFrame, p) < dist(b.geometry.logicalFrame, p)
        }
    }

    private static func dist(_ r: CGRect, _ p: CGPoint) -> CGFloat {
        let dx = max(r.minX - p.x, 0, p.x - r.maxX), dy = max(r.minY - p.y, 0, p.y - r.maxY)
        return dx * dx + dy * dy
    }

    /// Usable (visible) frame of the screen holding most of a window, top-left coordinates.
    public static func usableFrame(forWindow frame: CGRect) -> CGRect {
        let screens = NSScreen.screens
        let best = screens.max { a, b in
            topLeft(a.frame).intersection(frame).area < topLeft(b.frame).intersection(frame).area
        } ?? NSScreen.main
        return topLeft(best?.visibleFrame ?? .zero)
    }
}

extension CGRect {
    var area: CGFloat { isNull ? 0 : width * height }
}
