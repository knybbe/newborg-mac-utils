// Window Menu — original clean-room implementation for Newborg Mac Utils (MIT).
import AppKit
import ApplicationServices
import NewborgCore

/// Reads an app's menu bar through Accessibility, lazily, and turns it into native NSMenus whose
/// items press the original AX menu item. Nothing is cached beyond one strip session.
@MainActor
final class MenuBarReader: NSObject, NSMenuDelegate {
    struct TopLevel {
        let title: String
        let element: AXUIElement
    }

    let pid: pid_t
    private var elementsByMenu: [ObjectIdentifier: AXUIElement] = [:]

    init(pid: pid_t) { self.pid = pid }

    private func attr<T>(_ el: AXUIElement, _ name: String) -> T? {
        var v: AnyObject?
        guard AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success, let v else { return nil }
        if T.self == AXUIElement.self, CFGetTypeID(v) != AXUIElementGetTypeID() { return nil }
        return v as? T
    }

    private func children(_ el: AXUIElement) -> [AXUIElement] {
        (attr(el, kAXChildrenAttribute) as [AXUIElement]?) ?? []
    }

    /// Top-level menus without the Apple menu. Empty when the app exposes no AX menu bar.
    func topLevel() -> [TopLevel] {
        let app = AXWindow.application(pid)
        guard let bar: AXUIElement = attr(app, kAXMenuBarAttribute) else { return [] }
        let items = children(bar)
        return items.enumerated().compactMap { i, el in
            guard i > 0, let t: String = attr(el, kAXTitleAttribute), !t.isEmpty else { return nil }
            return TopLevel(title: t, element: el)
        }
    }

    func node(for el: AXUIElement) -> MenuNode {
        let title: String = attr(el, kAXTitleAttribute) ?? ""
        let enabled: Bool = attr(el, kAXEnabledAttribute) ?? true
        let mark: String? = attr(el, kAXMenuItemMarkCharAttribute)
        let cmd: String? = attr(el, kAXMenuItemCmdCharAttribute)
        let mods: Int? = (attr(el, kAXMenuItemCmdModifiersAttribute) as NSNumber?)?.intValue
        let sub = !children(el).isEmpty
        return MenuNode(title: title, isEnabled: enabled, isChecked: !(mark ?? "").isEmpty, cmdChar: cmd, cmdModifiers: mods, hasSubmenu: sub)
    }

    /// An empty NSMenu that fills itself from AX right before it opens.
    func makeMenu(for menuOwner: AXUIElement, title: String) -> NSMenu {
        let menu = NSMenu(title: title)
        menu.autoenablesItems = false
        menu.delegate = self
        elementsByMenu[ObjectIdentifier(menu)] = menuOwner
        return menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let owner = elementsByMenu[ObjectIdentifier(menu)] else { return }
        menu.removeAllItems()
        // A menu bar item / submenu item has one AXMenu child holding the items.
        let axMenu = children(owner).first { (attr($0, kAXRoleAttribute) as String?) == (kAXMenuRole as String) } ?? owner
        var lastWasSeparator = true
        for el in children(axMenu) {
            let n = node(for: el)
            if n.isSeparator {
                if !lastWasSeparator { menu.addItem(.separator()) }
                lastWasSeparator = true
                continue
            }
            let item = n.makeItem()
            if n.hasSubmenu {
                item.submenu = makeMenu(for: el, title: n.title)
            } else {
                item.target = self
                item.action = #selector(press(_:))
                item.representedObject = AXElementBox(el)
            }
            menu.addItem(item)
            lastWasSeparator = false
        }
        if menu.items.last?.isSeparatorItem == true { menu.removeItem(at: menu.numberOfItems - 1) }
        if menu.items.isEmpty {
            let none = NSMenuItem(title: "No items", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
    }

    /// Presses the original item, but only if its app is still the frontmost one.
    @objc func press(_ sender: NSMenuItem) {
        guard let box = sender.representedObject as? AXElementBox,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
        // Let our popup finish closing before the target app reacts (dialogs, sheets).
        asyncOnMain { AXUIElementPerformAction(box.element, kAXPressAction as CFString) }
    }

    /// Opens the app's real menu in the system menu bar (used for Help, whose search field lives there).
    func openInSystemMenuBar(_ top: TopLevel) {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
        AXUIElementPerformAction(top.element, kAXPressAction as CFString)
    }
}

/// `@unchecked Sendable`: immutable, and AX elements may be used from any thread.
final class AXElementBox: NSObject, @unchecked Sendable {
    let element: AXUIElement
    init(_ e: AXUIElement) { element = e }
}
