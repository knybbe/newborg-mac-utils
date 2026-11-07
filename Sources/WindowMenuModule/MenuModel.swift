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
public struct MenuNode: Equatable {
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

/// Where the title-bar strip goes, in global top-left coordinates.
public enum StripPlacement {
    public static let gapAfterTrafficLights: CGFloat = 8
    public static let trailingMargin: CGFloat = 12
    public static let height: CGFloat = 22
    public static let minimumWidth: CGFloat = 30

    /// - Parameters:
    ///   - window: window frame (top-left global).
    ///   - trafficLights: frame of the right-most traffic-light button, if the app exposes it.
    ///   - desiredWidth: width the strip would like (collapsed pill or full title row).
    ///   - screen: the screen frame holding the window (top-left global).
    /// - Returns: nil when there is not enough room or the title bar is off-screen.
    public static func frame(window: CGRect, trafficLights: CGRect?, desiredWidth: CGFloat, screen: CGRect) -> CGRect? {
        let x = (trafficLights?.maxX ?? (window.minX + 70)) + gapAfterTrafficLights
        let centerY = trafficLights?.midY ?? (window.minY + 14)
        let y = (centerY - height / 2).rounded()
        let room = window.maxX - trailingMargin - x
        let width = min(desiredWidth, room)
        guard width >= minimumWidth else { return nil }
        let r = CGRect(x: x.rounded(), y: y, width: width.rounded(), height: height)
        guard screen.intersects(r), r.minY >= screen.minY - 1 else { return nil }
        return r
    }
}
