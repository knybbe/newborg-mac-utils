// Window Menu — original clean-room implementation for Newborg Mac Utils (MIT).
// Visual/interaction targets come from MacWinMenu README + issue/commit observables only.
import AppKit
import Combine
import NewborgCore
import os

/// Floating non-activating overlay: a thin tinted hover band over the traffic lights when
/// collapsed; a full-width title-bar strip of menu titles when expanded.
@MainActor
final class TitleBarStripController: NSObject, NSMenuDelegate {
    private var panel: NSPanel?
    private let root = NSView()
    private let bandFill = NSView()
    private let effect = NSVisualEffectView()
    private let stack = NSStackView()
    private var reader: MenuBarReader?
    private var topLevels: [MenuBarReader.TopLevel] = []
    private var titleButtons: [NSButton] = []
    private var snapshot: WindowSnapshot?
    private(set) var expanded = false
    private(set) var pinned = false
    /// After the first explicit title click, hovering another title switches the open menu.
    private var navigationArmed = false
    private var activeMenuIndex: Int?
    private let hideWork = MainWork()
    private let collapseWork = MainWork()
    private var lastFrame: CGRect?
    private var menuOpen = false
    private var trackingArea: NSTrackingArea?
    private var openMenu: NSMenu?
    private var pendingHoverIndex: Int?
    private var eventTap: CFMachPort?
    private var eventTapSource: CFRunLoopSource?
    /// Registered with `HookSupervisor` only while the hover-switch tap exists (an NSMenu is open).
    private var tapHookToken: HookToken?
    private let log = Logger(subsystem: "fi.iki.kny.NewborgMacUtils", category: "windowMenu")

    var isVisible: Bool { panel?.isVisible ?? false }

    func makePanel() -> NSPanel {
        if let panel { return panel }
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 80, height: StripPlacement.hoverBandHeight),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isFloatingPanel = true
        p.level = .floating
        p.hidesOnDeactivate = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.becomesKeyOnlyIfNeeded = true
        // Not .transient: AppKit would order the panel out on a right-click or when an NSMenu opens.
        p.collectionBehavior = [.ignoresCycle, .fullScreenNone, .moveToActiveSpace]
        p.isReleasedWhenClosed = false

        root.wantsLayer = true
        root.layer?.masksToBounds = true

        bandFill.wantsLayer = true
        bandFill.layer?.backgroundColor = NSColor.gray.withAlphaComponent(StripPlacement.hoverBandOpacity).cgColor
        bandFill.autoresizingMask = [.width, .height]

        effect.material = .titlebar
        effect.state = .active
        effect.blendingMode = .behindWindow
        effect.wantsLayer = true
        effect.alphaValue = 0.94
        effect.isHidden = true

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 0
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 8)
        stack.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            stack.topAnchor.constraint(equalTo: effect.topAnchor),
            stack.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])

        root.addSubview(bandFill)
        root.addSubview(effect)
        effect.frame = root.bounds
        effect.autoresizingMask = [.width, .height]
        bandFill.frame = root.bounds
        p.contentView = root
        panel = p
        return p
    }

    // MARK: Lifecycle

    func update(for snap: WindowSnapshot?) {
        guard !menuOpen else { return }
        if SystemSurface.hasVisibleSessionOverlayWindow() { hide(); return }
        guard let snap, snap.window != nil, !snap.isFullScreen, snap.frame.width > 120,
              !SystemSurface.shouldIgnore(snap) else {
            hide(); snapshot = nil; return
        }
        let appChanged = snapshot?.pid != snap.pid
        let windowChanged = snapshot.map { $0.window != snap.window } ?? true
        snapshot = snap
        if appChanged {
            reader = MenuBarReader(pid: snap.pid)
            topLevels = []
            disarmNavigation()
        }
        if windowChanged && !pinned { setExpanded(false) }
        if let last = lastFrame, last.origin != snap.frame.origin, isVisible {
            hide()
            hideWork.schedule(after: 0.25) { [weak self] in self?.layoutAndShow() }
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
        hideWork.cancel(); collapseWork.cancel()
        stopEventTap()
        openMenu?.cancelTracking()
        panel?.orderOut(nil)
        panel = nil
        reader = nil
        snapshot = nil
        expanded = false
        pinned = false
        disarmNavigation()
    }

    // MARK: Expand / collapse

    func toggleFromHotKey() {
        if expanded && pinned { pinned = false; setExpanded(false) } else { pinned = true; setExpanded(true) }
    }

    func collapseIfOutside(_ p: CGPoint) {
        guard expanded, !menuOpen, let f = panel?.frame else { return }
        if menuWindowContains(p) { return }
        if !DisplayInventory.topLeft(f).insetBy(dx: -4, dy: -4).contains(p) {
            pinned = false
            setExpanded(false)
        }
    }

    /// An open `NSMenu` lives in its own window; a left-click there is not “outside” the strip.
    private func menuWindowContains(_ p: CGPoint) -> Bool {
        for w in NSApp.windows where w !== panel && w.className.contains("Menu") {
            if DisplayInventory.topLeft(w.frame).insetBy(dx: -4, dy: -4).contains(p) { return true }
        }
        return false
    }

    private func setExpanded(_ e: Bool) {
        if e && topLevels.isEmpty { topLevels = reader?.topLevel() ?? [] }
        expanded = e
        if !e { disarmNavigation() }
        rebuild()
        layoutAndShow()
    }

    private func disarmNavigation() {
        navigationArmed = false
        activeMenuIndex = nil
        pendingHoverIndex = nil
        refreshTitleHighlights()
    }

    private func rebuild() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        titleButtons = []
        bandFill.isHidden = expanded
        effect.isHidden = !expanded
        root.toolTip = expanded ? nil : "Hover to show application menu"

        if !expanded { return }

        if topLevels.isEmpty {
            let l = NSTextField(labelWithString: "This app does not expose menus")
            l.font = .systemFont(ofSize: StripPlacement.titleFontSize)
            l.textColor = .secondaryLabelColor
            stack.addArrangedSubview(l)
            return
        }
        for (i, t) in topLevels.enumerated() {
            let b = titleButton(title: t.title, tag: i)
            titleButtons.append(b)
            stack.addArrangedSubview(b)
        }
        refreshTitleHighlights()
    }

    private func titleButton(title: String, tag: Int) -> NSButton {
        let b = NSButton()
        b.bezelStyle = .recessed
        b.isBordered = false
        b.setButtonType(.momentaryChange)
        b.font = .systemFont(ofSize: StripPlacement.titleFontSize, weight: .regular)
        b.title = title
        b.contentTintColor = .labelColor
        b.tag = tag
        b.target = self
        b.action = #selector(titleClicked(_:))
        // Right-click (and control-click via leftMouseUp) must open the same menu, not dismiss the strip.
        b.sendAction(on: [.leftMouseUp, .rightMouseUp])
        b.translatesAutoresizingMaskIntoConstraints = false
        b.heightAnchor.constraint(equalToConstant: 22).isActive = true
        let pad: CGFloat = (title == "" || title.count <= 1) ? 10 : 8
        let w = (title as NSString).size(withAttributes: [.font: b.font!]).width + pad * 2
        b.widthAnchor.constraint(equalToConstant: ceil(w)).isActive = true
        // Hover tracking per title for armed navigation.
        b.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: ["tag": tag]))
        return b
    }

    private func refreshTitleHighlights() {
        for b in titleButtons {
            let on = navigationArmed && activeMenuIndex == b.tag
            b.wantsLayer = true
            b.layer?.cornerRadius = 4
            b.layer?.backgroundColor = on ? NSColor.labelColor.withAlphaComponent(0.12).cgColor : nil
        }
    }

    private func layoutAndShow() {
        guard let snap = snapshot else { return }
        let p = makePanel()
        let lights = snap.window?.trafficLightsFrame ?? snap.window?.zoomButtonFrame
        let screen = DisplayInventory.display(containing: CGPoint(x: snap.frame.midX, y: snap.frame.minY + 10))?.geometry.logicalFrame ?? .zero
        let r: CGRect?
        if expanded {
            r = StripPlacement.expandedFrame(window: snap.frame, trafficLights: lights, screen: screen)
            applyExpandedChrome(height: r?.height ?? StripPlacement.minimumTitleBarHeight)
        } else {
            r = StripPlacement.collapsedFrame(window: snap.frame, trafficLights: lights, screen: screen)
            root.layer?.cornerRadius = 0
            root.layer?.maskedCorners = []
        }
        guard let r else { hide(); return }
        if expanded && stack.arrangedSubviews.isEmpty { rebuild() }
        p.setFrame(DisplayInventory.appKit(r), display: true)
        bandFill.frame = root.bounds
        effect.frame = root.bounds
        p.orderFrontRegardless()
        installRootTracking()
    }

    private func applyExpandedChrome(height: CGFloat) {
        let radius = StripPlacement.windowCornerRadius
        root.layer?.cornerRadius = radius
        // Round only the top corners (AppKit layer: minY is bottom in layer space after AppKit flip —
        // NSView layers use top-left for macOS 11+ with isGeometryFlipped considerations).
        // For a non-flipped layer on NSPanel contentView, maxY corners are the visual top.
        root.layer?.maskedCorners = [.layerMaxXMaxYCorner, .layerMinXMaxYCorner]
        // Hairline under the strip like a title-bar separator.
        if root.layer?.sublayers?.contains(where: { $0.name == "nmu-sep" }) != true {
            let sep = CALayer()
            sep.name = "nmu-sep"
            sep.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
            root.layer?.addSublayer(sep)
        }
        if let sep = root.layer?.sublayers?.first(where: { $0.name == "nmu-sep" }) {
            let inset = radius * 0.35
            sep.frame = CGRect(x: inset, y: 0, width: max(root.bounds.width - inset * 2, 0), height: 1)
            sep.isHidden = !expanded
        }
    }

    private func installRootTracking() {
        if let t = trackingArea { root.removeTrackingArea(t) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: ["root": true])
        root.addTrackingArea(t)
        trackingArea = t
    }

    // MARK: Pointer

    @objc func mouseEntered(with event: NSEvent) {
        collapseWork.cancel()
        let tag = event.trackingArea?.userInfo?["tag"] as? Int
        if let tag, expanded {
            if navigationArmed, tag != activeMenuIndex {
                openTopLevel(at: tag, fromHover: true)
            }
            return
        }
        if event.trackingArea?.userInfo?["root"] as? Bool == true || tag == nil {
            if !expanded { setExpanded(true) }
        }
    }

    @objc func mouseExited(with event: NSEvent) {
        if event.trackingArea?.userInfo?["tag"] as? Int != nil { return }
        guard !pinned, !navigationArmed else { return }
        collapseWork.schedule(after: StripPlacement.leaveDismissGrace) { [weak self] in
            guard let self, !self.menuOpen, !self.pinned, !self.navigationArmed else { return }
            self.setExpanded(false)
        }
    }

    @objc private func titleClicked(_ b: NSButton) {
        openTopLevel(at: b.tag, fromHover: false)
    }

    private func openTopLevel(at index: Int, fromHover: Bool) {
        guard index >= 0, index < topLevels.count, let reader else { return }
        if fromHover, !navigationArmed { return }

        if menuOpen, let openMenu {
            // Switch: cancel current popup; reopen after close via pendingHoverIndex.
            pendingHoverIndex = index
            openMenu.cancelTracking()
            return
        }

        if !fromHover {
            navigationArmed = true
            pinned = true
        }
        activeMenuIndex = index
        refreshTitleHighlights()

        let top = topLevels[index]
        let menu = reader.makeMenu(for: top.element, title: top.title)
        if top.title == "Help" || top.title == NSLocalizedString("Help", comment: "") {
            menu.delegate?.menuNeedsUpdate?(menu)
            menu.insertItem(withTitle: "Search Help…", action: #selector(openHelp(_:)), keyEquivalent: "", at: 0).target = self
            menu.items.first?.representedObject = top.title
            menu.insertItem(.separator(), at: 1)
            menu.delegate = nil
        }

        guard let button = titleButtons.first(where: { $0.tag == index }) ?? stack.arrangedSubviews[safe: index] as? NSButton else { return }
        menuOpen = true
        openMenu = menu
        startEventTap()
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -3), in: button)
        stopEventTap()
        openMenu = nil
        menuOpen = false

        if let pending = pendingHoverIndex, pending != index {
            pendingHoverIndex = nil
            openTopLevel(at: pending, fromHover: true)
            return
        }
        pendingHoverIndex = nil

        // After close: keep strip if pinned/armed unless an action collapsed us.
        activeMenuIndex = nil
        refreshTitleHighlights()
        if !pinned { setExpanded(false) }
    }

    @objc private func openHelp(_ sender: NSMenuItem) {
        guard let top = topLevels.first(where: { $0.title == sender.representedObject as? String }) else { return }
        let title = top.title
        asyncOnMain { [weak self] in
            guard let self, let top = self.topLevels.first(where: { $0.title == title }) else { return }
            self.reader?.openInSystemMenuBar(top)
        }
    }

    // MARK: Event tap (hover-switch while NSMenu is tracking)

    private func startEventTap() {
        stopEventTap()
        guard createEventTap() else { return }
        tapHookToken = HookSupervisor.shared.register(self)
    }

    /// Creates and enables the listen-only tap (mouse-moved and left-down only, as before).
    private func createEventTap() -> Bool {
        let mask: CGEventMask = (1 << CGEventType.mouseMoved.rawValue) | (1 << CGEventType.leftMouseDown.rawValue)
        // Runs on the main run loop; `runOnMain` stays synchronous there. Only Sendable values cross.
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let controller = Unmanaged<TitleBarStripController>.fromOpaque(refcon).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                runOnMain { controller.reenableEventTap(reason: type == .tapDisabledByTimeout ? "disabledByTimeout" : "disabledByUserInput") }
            } else {
                runOnMain { controller.handleTap(type: type) }
            }
            return Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                          eventsOfInterest: mask, callback: callback,
                                          userInfo: UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())) else { return false }
        guard let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            return false
        }
        eventTap = tap
        eventTapSource = src
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        // Also in event-tracking mode so it fires during NSMenu's modal loop.
        let tracking = CFRunLoopMode(RunLoop.Mode.eventTracking.rawValue as CFString)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, tracking)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    private func stopEventTap() {
        HookSupervisor.shared.unregister(tapHookToken)
        tapHookToken = nil
        removeEventTap()
    }

    private func removeEventTap() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let src = eventTapSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes)
            let tracking = CFRunLoopMode(RunLoop.Mode.eventTracking.rawValue as CFString)
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, tracking)
        }
        eventTap = nil
        eventTapSource = nil
    }

    /// macOS disables a tap whose callback was slow or on user input; switch it straight back on.
    private func reenableEventTap(reason: String) {
        guard let tap = eventTap else { return }
        CGEvent.tapEnable(tap: tap, enable: true)
        log.notice("Title-bar tap re-enabled (reason: \(reason, privacy: .public))")
    }

    private func handleTap(type: CGEventType) {
        let screenPt = NSEvent.mouseLocation // AppKit bottom-left
        let topLeft = DisplayInventory.topLeft(CGRect(origin: screenPt, size: .zero)).origin

        if type == .leftMouseDown {
            // Outside strip + menu → let menu dismiss naturally; clear pin on next close.
            if let panelFrame = panel?.frame {
                let strip = DisplayInventory.topLeft(panelFrame)
                if !strip.insetBy(dx: -4, dy: -4).contains(topLeft) {
                    // May still be inside the popup; NSMenu handles that.
                }
            }
            return
        }

        guard navigationArmed, menuOpen else { return }
        if let idx = titleIndex(atTopLeft: topLeft), idx != activeMenuIndex {
            pendingHoverIndex = idx
            openMenu?.cancelTracking()
        }
    }

    private func titleIndex(atTopLeft p: CGPoint) -> Int? {
        guard expanded, !titleButtons.isEmpty else { return nil }
        // Contiguous X zones across the strip (system menu bar style).
        var frames: [(Int, CGRect)] = []
        for b in titleButtons {
            // button window coords are AppKit; convert to top-left global via panel.
            guard let win = b.window else { continue }
            let screenRect = win.convertToScreen(b.convert(b.bounds, to: nil))
            let tl = DisplayInventory.topLeft(screenRect)
            frames.append((b.tag, tl))
        }
        frames.sort { $0.0 < $1.0 }
        guard let first = frames.first, let last = frames.last else { return nil }
        if p.y < min(first.1.minY, last.1.minY) - 4 || p.y > max(first.1.maxY, last.1.maxY) + 4 { return nil }
        if p.x < first.1.minX || p.x > last.1.maxX { return nil }
        for (i, f) in frames {
            let midRight: CGFloat
            if let next = frames.first(where: { $0.0 == i + 1 }) {
                midRight = (f.maxX + next.1.minX) / 2
            } else {
                midRight = f.maxX + 20
            }
            let midLeft: CGFloat
            if let prev = frames.first(where: { $0.0 == i - 1 }) {
                midLeft = (prev.1.maxX + f.minX) / 2
            } else {
                midLeft = f.minX - 20
            }
            if p.x >= midLeft && p.x < midRight { return i }
        }
        return nil
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

extension TitleBarStripController: SupervisedHook {
    var hookName: String { "title-bar-tap" }

    /// Only registered while the tap should be on (an NSMenu from the strip is open).
    func checkHealth(_ trigger: HookTrigger) -> HookHealth {
        guard let tap = eventTap else { return .unhealthy(reason: "missing") }
        guard CFMachPortIsValid(tap) else { return .unhealthy(reason: "invalid-port") }
        return CGEvent.tapIsEnabled(tap: tap) ? .healthy : .unhealthy(reason: "disabled")
    }

    @discardableResult
    func reinstall(_ trigger: HookTrigger, reason: String) -> Bool {
        if let tap = eventTap, CFMachPortIsValid(tap) {
            CGEvent.tapEnable(tap: tap, enable: true)
        } else {
            removeEventTap()
            _ = createEventTap()
        }
        return eventTap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false
    }
}
