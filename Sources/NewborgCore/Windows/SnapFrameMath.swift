import CoreGraphics

/// Pure rectangle math for putting a window into a snap target, in global top-left (AX/CG)
/// coordinates. `visible` is the screen's usable area: `NSScreen.visibleFrame` (menu bar and Dock
/// excluded) converted to top-left coordinates.
public enum SnapFrameMath {
    /// Allowed difference, in points, before a read-back counts as wrong.
    public static let tolerance: CGFloat = 1

    /// The frame to request: `target` trimmed to `visible`. A zone always lies inside the usable
    /// area, but pixel → point rounding (non-integer scales) or a Dock that grew since the layout
    /// was checked can push it a fraction past the Dock; the request never reaches under it.
    /// Trimming (not shifting) keeps the edges the zone shares with its neighbours. A target that
    /// lies completely outside `visible` is moved in instead (and shortened if it is too big).
    public static func clamp(_ target: CGRect, to visible: CGRect) -> CGRect {
        guard visible.width > 0, visible.height > 0 else { return target }
        let (x, w) = clampSpan(target.minX, target.width, visible.minX, visible.maxX)
        let (y, h) = clampSpan(target.minY, target.height, visible.minY, visible.maxY)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    private static func clampSpan(_ start: CGFloat, _ length: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> (CGFloat, CGFloat) {
        let a = max(start, lo), b = min(start + length, hi)
        if b - a >= 1 { return (a, b - a) }
        let len = min(length, hi - lo)
        return (min(max(start, lo), hi - len), len)
    }

    /// True when the window's bottom (or right) edge reaches past the usable area, e.g. under the
    /// Dock or off the bottom of the screen.
    public static func overhangs(_ actual: CGRect, _ visible: CGRect) -> Bool {
        actual.maxY > visible.maxY + tolerance || actual.maxX > visible.maxX + tolerance
            || actual.minY < visible.minY - tolerance || actual.minX < visible.minX - tolerance
    }

    /// Where to move a window that kept a larger size than `target` (the app enforces a minimum
    /// size) so it stays on the usable desktop instead of hanging under the Dock: the target's
    /// top-left, pulled up/left just enough to keep the whole frame inside `visible`. Returns nil
    /// when the window is already there (within `tolerance`) or `visible` is empty.
    public static func keepInsideOrigin(actual: CGRect, target: CGRect, visible: CGRect) -> CGPoint? {
        guard visible.width > 0, visible.height > 0 else { return nil }
        let x = max(visible.minX, min(target.minX, visible.maxX - actual.width))
        let y = max(visible.minY, min(target.minY, visible.maxY - actual.height))
        if abs(x - actual.minX) <= tolerance && abs(y - actual.minY) <= tolerance { return nil }
        return CGPoint(x: x, y: y)
    }

    /// True when a frame that matched the target right after writing has since drifted (the app
    /// restored its old size or position asynchronously, or the end of the drag moved it again).
    public static func drifted(settled: CGRect?, firstReadBack: CGRect?, target: CGRect) -> Bool {
        guard let first = firstReadBack, let now = settled else { return false }
        return !AXFrameWritePlan.needsRetry(actual: first, target: target)
            && AXFrameWritePlan.needsRetry(actual: now, target: target)
    }
}
