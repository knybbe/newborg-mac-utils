import CoreGraphics

/// Height policy for the menu bar popover: the panel area grows to fit its content and is only
/// capped by the screen's visible height (minus the popover's fixed chrome), so no scrollbar
/// appears unless the content genuinely cannot fit on screen.
public enum PopoverSizing {
    /// Header, permission banner, tab picker, footer, padding and the popover arrow/margins.
    public static let reservedChrome: CGFloat = 220
    /// Never shrink the panel below this, even on tiny screens.
    public static let minimumPanelHeight: CGFloat = 200

    public static func maxPanelHeight(screenVisibleHeight: CGFloat?) -> CGFloat {
        guard let h = screenVisibleHeight, h > 0 else { return .infinity }
        return max(minimumPanelHeight, h - reservedChrome)
    }

    public static func needsScroll(contentHeight: CGFloat, screenVisibleHeight: CGFloat?) -> Bool {
        contentHeight > maxPanelHeight(screenVisibleHeight: screenVisibleHeight)
    }
}
