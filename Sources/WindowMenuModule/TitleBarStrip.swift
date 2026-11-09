// Window Menu — original clean-room implementation for Newborg Mac Utils (MIT).
import AppKit
import Combine
import NewborgCore

/// A small non-activating panel over the focused window's title bar. Collapsed, it is a compact
/// pill next to the traffic lights; expanded, it shows the app's menu titles which open native menus.
final class TitleBarStripController: NSObject {
    private var panel: NSPanel?
    private let effect = NSVisualEffectView()
    private let stack = NSStackView()
    private var reader: MenuBarReader?
    private var topLevels: [MenuBarReader.TopLevel] = []
    private var snapshot: WindowSnapshot?
    private(set) var expanded = false
    private(set) var pinned = false
    private var hideWork: DispatchWorkItem?
    private var collapseWork: DispatchWorkItem?
    private var lastFrame: CGRect?
    private var menuOpen = false
    private var trackingArea: NSTrackingArea?

    var isVisible: Bool { panel?.isVisible ?? false }

    func makePanel() -> NSPanel {
        if let panel { return panel }
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 30, height: StripPlacement.height),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isFloatingPanel = true
        p.level = .floating
        p.hidesOnDeactivate = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.becomesKeyOnlyIfNeeded = true
        p.collectionBehavior = [.transient, .ignoresCycle, .fullScreenNone, .moveToActiveSpace]
        p.isReleasedWhenClosed = false
        effect.material = .menu
        effect.state = .active
        effect.blendingMode = .behindWindow
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 7
        effect.layer?.masksToBounds = true
        stack.orientation = .horizontal
        stack.spacing = 0
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 4, bottom: 0, right: 4)
        stack.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            stack.topAnchor.constraint(equalTo: effect.topAnchor),
            stack.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])
        p.contentView = effect
        panel = p
        return p
    }

    // MARK: Lifecycle

    func update(for snap: WindowSnapshot?) {
        guard !menuOpen else { return }
        guard let snap, !snap.isFullScreen, snap.frame.width > 120 else { hide(); snapshot = nil; return }
        let appChanged = snapshot?.pid != snap.pid
        let windowChanged = snapshot.map { $0.window != snap.window } ?? true
        snapshot = snap
        if appChanged {
            reader = MenuBarReader(pid: snap.pid)
            topLevels = []
        }
        if windowChanged && !pinned { setExpanded(false) }
        // While the window moves, hide; reappear once it settles (one-shot, no timer loop).
        if let last = lastFrame, last.origin != snap.frame.origin, isVisible {
            hide()
            hideWork?.cancel()
            let w = DispatchWorkItem { [weak self] in self?.layoutAndShow() }
            hideWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: w)
            lastFrame = snap.frame
            return
        }
        lastFrame = snap.frame
        layoutAndShow()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    func tearDown() {
        hideWork?.cancel(); collapseWork?.cancel()
        panel?.orderOut(nil)
        panel = nil
        reader = nil
        snapshot = nil
        expanded = false
        pinned = false
    }

    // MARK: Expand / collapse

    func toggleFromHotKey() {
        if expanded && pinned { pinned = false; setExpanded(false) } else { pinned = true; setExpanded(true) }
    }

    func collapseIfOutside(_ p: CGPoint) {
        guard expanded, !menuOpen, let f = panel?.frame else { return }
        if !DisplayInventory.topLeft(f).insetBy(dx: -4, dy: -4).contains(p) { pinned = false; setExpanded(false) }
    }

    private func setExpanded(_ e: Bool) {
        if e && topLevels.isEmpty { topLevels = reader?.topLevel() ?? [] }
        expanded = e
        rebuild()
        layoutAndShow()
    }

    private func rebuild() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if !expanded {
            let b = stripButton(title: nil, symbol: "menubar.rectangle", tag: -1)
            b.toolTip = "Show menus (\(SettingsStore.shared.settings.menuHotKey.label))"
            b.setAccessibilityLabel("Show app menus")
            stack.addArrangedSubview(b)
            return
        }
        if topLevels.isEmpty {
            let l = NSTextField(labelWithString: "This app does not expose menus")
            l.font = .systemFont(ofSize: 12)
            l.textColor = .secondaryLabelColor
            stack.addArrangedSubview(l)
            return
        }
        for (i, t) in topLevels.enumerated() {
            stack.addArrangedSubview(stripButton(title: t.title, symbol: nil, tag: i))
        }
    }

    private func stripButton(title: String?, symbol: String?, tag: Int) -> NSButton {
        let b = NSButton()
        b.bezelStyle = .recessed
        b.isBordered = false
        b.setButtonType(.momentaryChange)
        b.font = .systemFont(ofSize: 13, weight: tag == 0 ? .semibold : .regular)
        if let title { b.title = title } else { b.title = "" }
        if let symbol {
            b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Menus")?
                .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))
            b.imagePosition = .imageOnly
        }
        b.contentTintColor = .labelColor
        b.tag = tag
        b.target = self
        b.action = #selector(clicked(_:))
        b.translatesAutoresizingMaskIntoConstraints = false
        b.heightAnchor.constraint(equalToConstant: StripPlacement.height).isActive = true
        let w = title.map { ($0 as NSString).size(withAttributes: [.font: b.font!]).width + 16 } ?? 26
        b.widthAnchor.constraint(equalToConstant: ceil(w)).isActive = true
        return b
    }

    private var desiredWidth: CGFloat {
        stack.arrangedSubviews.reduce(8) { $0 + ($1.fittingSize.width > 0 ? $1.fittingSize.width : 26) }
    }

    private func layoutAndShow() {
        guard let snap = snapshot else { return }
        let p = makePanel()
        if stack.arrangedSubviews.isEmpty { rebuild() }
        let zoom = snap.window.zoomButtonFrame
        let screen = DisplayInventory.display(containing: CGPoint(x: snap.frame.midX, y: snap.frame.minY + 10))?.geometry.logicalFrame ?? .zero
        guard let r = StripPlacement.frame(window: snap.frame, trafficLights: zoom, desiredWidth: desiredWidth, screen: screen) else { hide(); return }
        p.setFrame(DisplayInventory.appKit(r), display: true)
        p.orderFrontRegardless()
        installTracking()
    }

    private func installTracking() {
        if let t = trackingArea { effect.removeTrackingArea(t) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        effect.addTrackingArea(t)
        trackingArea = t
    }

    @objc func mouseEntered(with event: NSEvent) {
        collapseWork?.cancel()
        if !expanded { setExpanded(true) }
    }

    @objc func mouseExited(with event: NSEvent) {
        guard !pinned else { return }
        collapseWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, !self.menuOpen, !self.pinned else { return }
            self.setExpanded(false)
        }
        collapseWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: w) // grace period
    }

    @objc private func clicked(_ b: NSButton) {
        if b.tag < 0 { pinned = true; setExpanded(true); return }
        guard b.tag < topLevels.count, let reader else { return }
        let top = topLevels[b.tag]
        let menu = reader.makeMenu(for: top.element, title: top.title)
        if top.title == "Help" || top.title == NSLocalizedString("Help", comment: "") {
            menu.delegate?.menuNeedsUpdate?(menu)
            menu.insertItem(withTitle: "Search Help…", action: #selector(openHelp(_:)), keyEquivalent: "", at: 0).target = self
            menu.items.first?.representedObject = top.title
            menu.insertItem(.separator(), at: 1)
            menu.delegate = nil
        }
        menuOpen = true
        // popUp runs its own event-tracking loop and returns when the menu closes.
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -3), in: b)
        menuOpen = false
        if !pinned { setExpanded(false) }
    }

    @objc private func openHelp(_ sender: NSMenuItem) {
        guard let top = topLevels.first(where: { $0.title == sender.representedObject as? String }) else { return }
        DispatchQueue.main.async { [weak self] in self?.reader?.openInSystemMenuBar(top) }
    }
}
