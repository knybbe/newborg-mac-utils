import AppKit

/// Which hooks `PointerMonitor` installs in each state. Pure data so tests can check it without
/// AppKit UI. Idle hooks must leave clicks in Newborg's own UI (the status-item popover, menus,
/// settings) untouched: no event tap and no local mouse monitor.
struct PointerHookPlan: Equatable {
    /// Events delivered to other apps.
    var globalMonitor: NSEvent.EventTypeMask
    /// Events delivered to Newborg's own windows.
    var localMonitor: NSEvent.EventTypeMask
    /// Extra local monitor, only while a snap drag is active (the overlay can make mouse events local).
    var dragLocalMonitor: NSEvent.EventTypeMask
    /// Listen-only session tap event types; empty means no tap.
    var sessionTap: [CGEventType]

    static let idle = PointerHookPlan(
        globalMonitor: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .flagsChanged, .keyDown],
        localMonitor: [.flagsChanged, .keyDown],
        dragLocalMonitor: [],
        sessionTap: [])

    static let dragging = PointerHookPlan(
        globalMonitor: idle.globalMonitor,
        localMonitor: idle.localMonitor,
        dragLocalMonitor: [.leftMouseDown, .leftMouseDragged, .leftMouseUp],
        sessionTap: [.leftMouseDown, .leftMouseDragged, .leftMouseUp])

    static func plan(dragging: Bool) -> PointerHookPlan { dragging ? .dragging : .idle }

    var usesSessionTap: Bool { !sessionTap.isEmpty }
}

/// Listen-only global pointer/modifier events, shared by every module. Hooks are installed
/// only while someone subscribes; events are never consumed or synthesized.
///
/// Idle: a global `NSEvent` monitor (mouse, flags, Escape) plus a local monitor for flags and
/// Escape only. An always-on tap or local mouse monitor stops a transient `NSPopover` from
/// receiving clicks, so neither exists while idle.
///
/// During a snap drag (`beginDragMonitoring()` … `endDragMonitoring()`), a local mouse monitor and
/// a short-lived listen-only session `CGEvent` tap are added so mouse-dragged/up are not missed
/// when the overlay makes events local; the global monitor is reinstalled once at that point in
/// case it went silent. `PointerEventPipeline` drops copies seen by more than one source.
/// Handlers run on the main queue, never inside a monitor or tap callback.
public final class PointerMonitor {
    public static let shared = PointerMonitor()

    public enum Kind { case down, dragged, up, flags, escape }

    public struct Event {
        public var kind: Kind
        /// Global logical point, top-left origin (AX/CG space).
        public var location: CGPoint
        public var modifiers: NSEvent.ModifierFlags
    }

    public typealias Handler = (Event) -> Void
    private var handlers: [UUID: Handler] = [:]
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var dragLocalMonitor: Any?
    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private lazy var pipeline = PointerEventPipeline(
        reenableTap: { [weak self] in self?.reenableTap() },
        sink: { [weak self] e in self?.deliver(e) })

    private init() {}

    public func subscribe(_ handler: @escaping Handler) -> UUID {
        let id = UUID()
        handlers[id] = handler
        if !isInstalled { install() }
        return id
    }

    public func unsubscribe(_ id: UUID?) {
        guard let id else { return }
        handlers[id] = nil
        if handlers.isEmpty { uninstall() }
    }

    public var isInstalled: Bool { globalMonitor != nil || localMonitor != nil || isDragMonitoring }

    /// True between `beginDragMonitoring()` and `endDragMonitoring()` (or uninstall).
    public private(set) var isDragMonitoring = false

    /// The hooks that should be installed right now.
    var plan: PointerHookPlan { .plan(dragging: isDragMonitoring) }

    public static func globalTopLeft(_ p: NSPoint = NSEvent.mouseLocation) -> CGPoint {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGPoint(x: p.x, y: primaryHeight - p.y)
    }

    // MARK: Drag session

    /// Adds the drag-only hooks (local mouse monitor, listen-only tap) and reinstalls the global
    /// monitor once. No-op without subscribers or when already active. Main thread.
    public func beginDragMonitoring() {
        guard !handlers.isEmpty, !isDragMonitoring else { return }
        isDragMonitoring = true
        let p = plan
        // Drag hooks first, so nothing is missed while the global monitor is bounced.
        if p.usesSessionTap { installTap(p.sessionTap) }
        if !p.dragLocalMonitor.isEmpty {
            dragLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: p.dragLocalMonitor) { [weak self] e in
                self?.ingest(e, source: .local)
                return e
            }
        }
        // A global monitor can go silent; replace it once per drag (no idle timer).
        installGlobalMonitor(p.globalMonitor)
    }

    /// Removes the drag-only hooks. Idempotent; safe to call at any time. Main thread.
    public func endDragMonitoring() {
        guard isDragMonitoring else { return }
        isDragMonitoring = false
        removeTap()
        if let dragLocalMonitor { NSEvent.removeMonitor(dragLocalMonitor) }
        dragLocalMonitor = nil
    }

    // MARK: Install

    private func install() {
        let p = PointerHookPlan.idle
        installGlobalMonitor(p.globalMonitor)
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: p.localMonitor) { [weak self] e in
            self?.ingest(e, source: .local)
            return e
        }
    }

    /// Installs, or replaces, the global monitor.
    private func installGlobalMonitor(_ mask: NSEvent.EventTypeMask) {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] e in
            self?.ingest(e, source: .global)
        }
    }

    private func installTap(_ types: [CGEventType]) {
        guard tap == nil else { return }
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                        eventsOfInterest: mask, callback: pointerTapCallback,
                                        userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        guard let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0) else {
            CFMachPortInvalidate(t)
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        tap = t
        tapSource = src
    }

    private func removeTap() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        tap = nil
        tapSource = nil
    }

    private func uninstall() {
        endDragMonitoring()
        removeTap() // in case a tap somehow outlived the drag flag
        for m in [globalMonitor, localMonitor, dragLocalMonitor].compactMap({ $0 }) { NSEvent.removeMonitor(m) }
        globalMonitor = nil
        localMonitor = nil
        dragLocalMonitor = nil
    }

    private func reenableTap() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    // MARK: Event sources (main thread)

    /// Tap callback body: field reads plus a dedupe check, nothing else.
    fileprivate func tapReceived(_ type: CGEventType, _ e: CGEvent) {
        pipeline.ingest(type: type, timestamp: e.timestamp, location: e.location, flags: e.flags.rawValue,
                        keyCode: 0, source: .tap)
    }

    private func ingest(_ e: NSEvent, source: PointerEventPipeline.Source) {
        guard let type = CGEventType(rawValue: UInt32(e.type.rawValue)) else { return }
        // Belt and braces: a drag tap disabled without a notification is revived on the next event we see.
        if let tap, e.type != .flagsChanged, e.type != .keyDown, !CGEvent.tapIsEnabled(tap: tap) { reenableTap() }
        let cg = e.cgEvent
        pipeline.ingest(type: type, timestamp: cg?.timestamp ?? 0, location: cg?.location,
                        flags: UInt64(e.modifierFlags.rawValue),
                        keyCode: e.type == .keyDown ? Int64(e.keyCode) : 0, source: source)
    }

    private func deliver(_ e: Event) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            for h in self.handlers.values { h(e) }
        }
    }
}

private func pointerTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                                refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    if let refcon { Unmanaged<PointerMonitor>.fromOpaque(refcon).takeUnretainedValue().tapReceived(type, event) }
    return Unmanaged.passUnretained(event) // Listen-only: the event passes through untouched.
}
