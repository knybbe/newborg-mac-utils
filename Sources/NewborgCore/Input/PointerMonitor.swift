import AppKit
import os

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
///
/// Watchdog (only while subscribed): every ~5 s, and at once on wake, session switch and screen
/// changes, the idle monitors are reinstalled if the system saw modifier changes that we did not (`PointerHealthPolicy`), or unconditionally after wake/session/screen notifications; a
/// drag tap is re-enabled or recreated; then `healthCheckNotification` is posted so subscribers can
/// drop stuck state. No extra hooks are added in idle.
public final class PointerMonitor {
    public static let shared = PointerMonitor()

    /// Posted on the main thread after each watchdog check.
    public static let healthCheckNotification = Notification.Name("fi.iki.kny.NewborgMacUtils.PointerMonitor.healthCheck")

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
    private let log = Logger(subsystem: "fi.iki.kny.NewborgMacUtils", category: "input")

    // Watchdog state (main thread; monotonic seconds).
    private var healthTimer: Timer?
    private var healthObservers: [(NotificationCenter, NSObjectProtocol)] = []
    private var lastFlagsSeen: TimeInterval?
    private var globalInstalledAt: TimeInterval = 0
    private static func now() -> TimeInterval { ProcessInfo.processInfo.systemUptime }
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
        // A global monitor can go silent; replace it once per drag (the watchdog covers idle).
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
        installIdleMonitors()
        startWatchdog()
        log.info("Pointer monitor installed")
    }

    /// Installs, or replaces, the always-on global and local monitors (`PointerHookPlan.idle`).
    private func installIdleMonitors() {
        let p = PointerHookPlan.idle
        installGlobalMonitor(p.globalMonitor)
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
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
        globalInstalledAt = Self.now()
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
        stopWatchdog()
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

    // MARK: Watchdog (main thread)

    private func startWatchdog() {
        guard healthTimer == nil else { return }
        let t = Timer(timeInterval: PointerHealthPolicy.checkInterval, repeats: true) { [weak self] _ in
            self?.healthCheck(nil)
        }
        t.tolerance = PointerHealthPolicy.checkTolerance
        RunLoop.main.add(t, forMode: .common)
        healthTimer = t

        let ws = NSWorkspace.shared.notificationCenter
        let nc = NotificationCenter.default
        let watched: [(NotificationCenter, Notification.Name, PointerHealthPolicy.Reason)] = [
            (ws, NSWorkspace.didWakeNotification, .wake),
            (ws, NSWorkspace.screensDidWakeNotification, .wake),
            (ws, NSWorkspace.sessionDidBecomeActiveNotification, .session),
            (nc, NSApplication.didChangeScreenParametersNotification, .screens),
        ]
        for (center, name, reason) in watched {
            let o = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.healthCheck(reason)
            }
            healthObservers.append((center, o))
        }
    }

    private func stopWatchdog() {
        healthTimer?.invalidate()
        healthTimer = nil
        for (center, o) in healthObservers { center.removeObserver(o) }
        healthObservers = []
    }

    /// One watchdog pass. `forced` is set for wake/session/screen notifications, which always
    /// reinstall the idle monitors; timer passes ask `PointerHealthPolicy`.
    private func healthCheck(_ forced: PointerHealthPolicy.Reason?) {
        guard !handlers.isEmpty else { return }
        let now = Self.now()
        let reason = forced ?? PointerHealthPolicy.needsReinstall(
            now: now, ourLastFlags: lastFlagsSeen,
            systemSinceFlags: CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .flagsChanged),
            installedAt: globalInstalledAt)
        if let reason {
            installIdleMonitors()
            log.notice("Pointer monitors reinstalled (reason: \(reason.rawValue, privacy: .public))")
        }
        checkTap()
        NotificationCenter.default.post(name: Self.healthCheckNotification, object: self)
    }

    /// Revives the drag tap during a drag: recreated if its port died (or it is missing), re-enabled
    /// if macOS disabled it without telling us.
    private func checkTap() {
        guard isDragMonitoring else { return }
        if let t = tap, CFMachPortIsValid(t) {
            if !CGEvent.tapIsEnabled(tap: t) {
                reenableTap()
                log.notice("Drag tap re-enabled (reason: watchdog)")
            }
            return
        }
        let why = tap == nil ? "missing" : "invalid port"
        removeTap()
        installTap(plan.sessionTap)
        if tap != nil { log.notice("Drag tap recreated (reason: \(why, privacy: .public))") }
    }

    // MARK: Event sources (main thread)

    /// Tap callback body: field reads plus a dedupe check, nothing else.
    fileprivate func tapReceived(_ type: CGEventType, _ e: CGEvent) {
        if PointerEventPipeline.mustReenable(type) { // rare; the pipeline re-enables the tap
            let why = type == .tapDisabledByTimeout ? "disabledByTimeout" : "disabledByUserInput"
            log.notice("Drag tap re-enabled (reason: \(why, privacy: .public))")
        }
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
        // Watchdog bookkeeping: one clock read for the two rarer kinds, nothing else on the hot path.
        if e.kind == .flags { lastFlagsSeen = Self.now() }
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
