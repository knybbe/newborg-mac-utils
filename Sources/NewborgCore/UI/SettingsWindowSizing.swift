import CoreGraphics
import Foundation

/// Policy for the Settings `NSWindow`: SwiftUI’s `NSHostingController` default
/// `sizingOptions` will otherwise overwrite `minSize` with NavigationSplitView’s
/// intrinsic ~300×110 and shrink the window on reopen.
public enum SettingsWindowSizing {
    public static let defaultContentWidth: CGFloat = 760
    public static let defaultContentHeight: CGFloat = 560
    public static let minimumContentWidth: CGFloat = 680
    public static let minimumContentHeight: CGFloat = 480
    /// Leave room for menu bar / Dock when clamping to the visible screen.
    public static let screenChromePadding: CGFloat = 40

    public static var defaultContentSize: CGSize {
        CGSize(width: defaultContentWidth, height: defaultContentHeight)
    }

    public static var minimumContentSize: CGSize {
        CGSize(width: minimumContentWidth, height: minimumContentHeight)
    }

    /// Returns true when a saved/restored content size is unusable and must be discarded.
    public static func isUnusable(_ size: CGSize) -> Bool {
        size.width < minimumContentWidth || size.height < minimumContentHeight
    }

    /// Clamp a proposed content size up to the minimum and down to the visible screen.
    public static func clampedContentSize(_ proposed: CGSize, visibleScreen: CGRect) -> CGSize {
        let maxW = max(minimumContentWidth, visibleScreen.width - screenChromePadding)
        let maxH = max(minimumContentHeight, visibleScreen.height - screenChromePadding)
        let w = min(max(proposed.width, minimumContentWidth), maxW)
        let h = min(max(proposed.height, minimumContentHeight), maxH)
        return CGSize(width: w.rounded(), height: h.rounded())
    }

    /// Size to apply when opening Settings: keep a good current size, else the default, always clamped.
    public static func contentSizeForOpen(current: CGSize?, visibleScreen: CGRect) -> CGSize {
        let base: CGSize
        if let current, !isUnusable(current) {
            base = current
        } else {
            base = defaultContentSize
        }
        return clampedContentSize(base, visibleScreen: visibleScreen)
    }
}
