// Window Menu — original clean-room implementation for Newborg Mac Utils (MIT).
import AppKit

/// Keyboard shortcut of a menu item as reported by Accessibility.
public enum ShortcutFormatter {
    // AXMenuItemCmdModifiers bits.
    static let shiftBit = 1, optionBit = 2, controlBit = 4, noCommandBit = 8

    /// Returns the key equivalent and modifier flags for an NSMenuItem, or nil when there is none.
    public static func keyEquivalent(cmdChar: String?, modifiers: Int?) -> (key: String, flags: NSEvent.ModifierFlags)? {
        guard let c = cmdChar, !c.isEmpty, c.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return nil }
        let m = modifiers ?? 0
        var flags: NSEvent.ModifierFlags = []
        if m & noCommandBit == 0 { flags.insert(.command) }
        if m & shiftBit != 0 { flags.insert(.shift) }
        if m & optionBit != 0 { flags.insert(.option) }
        if m & controlBit != 0 { flags.insert(.control) }
        return (c.lowercased(), flags)
    }

    /// Human-readable label such as "⇧⌘S".
    public static func label(cmdChar: String?, modifiers: Int?) -> String? {
        guard let k = keyEquivalent(cmdChar: cmdChar, modifiers: modifiers) else { return nil }
        var s = ""
        if k.flags.contains(.control) { s += "⌃" }
        if k.flags.contains(.option) { s += "⌥" }
        if k.flags.contains(.shift) { s += "⇧" }
        if k.flags.contains(.command) { s += "⌘" }
        return s + k.key.uppercased()
    }
}

/// Value snapshot of one menu item, independent of AX, so menu building is testable.
public struct MenuNode: Equatable, Sendable {
    public var title: String
    public var isEnabled: Bool
    public var isChecked: Bool
    public var cmdChar: String?
    public var cmdModifiers: Int?
    public var hasSubmenu: Bool

    public init(title: String, isEnabled: Bool = true, isChecked: Bool = false, cmdChar: String? = nil,
                cmdModifiers: Int? = nil, hasSubmenu: Bool = false) {
        self.title = title; self.isEnabled = isEnabled; self.isChecked = isChecked
        self.cmdChar = cmdChar; self.cmdModifiers = cmdModifiers; self.hasSubmenu = hasSubmenu
    }

    public var isSeparator: Bool { title.isEmpty && !hasSubmenu }

    /// Builds the native item (without action/target, which the reader attaches).
    @MainActor
    public func makeItem() -> NSMenuItem {
        if isSeparator { return .separator() }
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = isEnabled
        item.state = isChecked ? .on : .off
        if let k = ShortcutFormatter.keyEquivalent(cmdChar: cmdChar, modifiers: cmdModifiers) {
            item.keyEquivalent = k.key
            item.keyEquivalentModifierMask = k.flags
        }
        return item
    }
}

/// Where the title-bar overlay goes, in global top-left coordinates.
/// Geometry matches the standalone MacWinMenu observable layout (hover band over the
/// traffic-light cluster when collapsed; full-width title-bar strip when expanded).
public enum StripPlacement {
    /// Collapsed hover-band height (standalone final value).
    public static let hoverBandHeight: CGFloat = 8
    /// Minimum collapsed band width when traffic lights are unknown.
    public static let collapsedMinWidth: CGFloat = 52
    /// Typical macOS window top corner radius the expanded strip mirrors.
    public static let windowCornerRadius: CGFloat = 20
    /// Collapsed band fill opacity (gray).
    public static let hoverBandOpacity: CGFloat = 0.4
    /// Leave-dismiss grace after pointer exits the strip (seconds).
    public static let leaveDismissGrace: TimeInterval = 0.42
    /// Expanded title font size.
    public static let titleFontSize: CGFloat = 13
    /// Fallback title-bar height when traffic lights are missing.
    public static let minimumTitleBarHeight: CGFloat = 28

    /// Thin band over the traffic-light cluster, flush with the window top.
    public static func collapsedFrame(window: CGRect, trafficLights: CGRect?, screen: CGRect) -> CGRect? {
        let lights = trafficLights ?? CGRect(x: window.minX + 7, y: window.minY + 6, width: collapsedMinWidth, height: 16)
        let width = max(lights.width, collapsedMinWidth)
        let r = CGRect(x: lights.minX.rounded(), y: window.minY.rounded(), width: width.rounded(), height: hoverBandHeight)
        guard screen.intersects(r), r.minY >= screen.minY - 1, r.maxY <= window.maxY else { return nil }
        return r
    }

    /// Full-width strip covering the title-bar / traffic-light area.
    public static func expandedFrame(window: CGRect, trafficLights: CGRect?, screen: CGRect) -> CGRect? {
        let topY = window.minY
        let height: CGFloat
        if let lights = trafficLights {
            height = max(lights.maxY - topY + 2, max(minimumTitleBarHeight, lights.height + 12))
        } else {
            height = minimumTitleBarHeight
        }
        let r = CGRect(x: window.minX.rounded(), y: topY.rounded(), width: window.width.rounded(), height: height.rounded())
        guard screen.intersects(r), r.minY >= screen.minY - 1 else { return nil }
        return r
    }
}
