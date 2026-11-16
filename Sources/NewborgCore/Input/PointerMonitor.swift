import AppKit

/// Listen-only global pointer/modifier events, shared by every module. Hooks are installed
/// only while someone subscribes; events are never consumed or synthesized.
///
/// Primary source is a listen-only session `CGEvent` tap on the main run loop. macOS disables taps
/// on timeout or user input; the callback re-enables at once. A local `NSEvent` monitor also sees
/// mouse/flags/Escape events delivered to Newborg's own windows (e.g. the snap overlay), and
/// `PointerEventPipeline` drops the copy the tap already delivered. If the tap cannot be created,
/// a global `NSEvent` monitor is the fallback. Handlers run on the main queue, outside the tap callback.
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
    private var monitors: [Any] = []
    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private lazy var pipeline = PointerEventPipeline(
        reenableTap: { [weak self] in self?.reenableTap() },
        sink: { [weak self] e in self?.deliver(e) })

    private static let eventTypes: [CGEventType] = [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .flagsChanged, .keyDown]
    private static let nsMask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .flagsChanged, .keyDown]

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

    public var isInstalled: Bool { tap != nil || !monitors.isEmpty }

    public static func globalTopLeft(_ p: NSPoint = NSEvent.mouseLocation) -> CGPoint {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGPoint(x: p.x, y: primaryHeight - p.y)
    }

    // MARK: Install

    private func install() {
        installTap()
        if let l = NSEvent.addLocalMonitorForEvents(matching: Self.nsMask, handler: { [weak self] e in
            self?.ingest(e, source: .local)
            return e
        }) {
            monitors.append(l)
        }
        if tap == nil, let g = NSEvent.addGlobalMonitorForEvents(matching: Self.nsMask, handler: { [weak self] e in
            self?.ingest(e, source: .global)
        }) {
            monitors.append(g)
        }
    }

    private func installTap() {
        let mask = Self.eventTypes.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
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

    private func uninstall() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        tap = nil
        tapSource = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    private func reenableTap() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    // MARK: Event sources (main thread)

    /// Tap callback body: field reads plus a dedupe check, nothing else.
    fileprivate func tapReceived(_ type: CGEventType, _ e: CGEvent) {
        pipeline.ingest(type: type, timestamp: e.timestamp, location: e.location, flags: e.flags.rawValue,
                        keyCode: type == .keyDown ? e.getIntegerValueField(.keyboardEventKeycode) : 0, source: .tap)
    }

    private func ingest(_ e: NSEvent, source: PointerEventPipeline.Source) {
        guard let type = CGEventType(rawValue: UInt32(e.type.rawValue)) else { return }
        // Belt and braces: a tap disabled without a notification is revived on the next click we see.
        if e.type == .leftMouseDown, let tap, !CGEvent.tapIsEnabled(tap: tap) { reenableTap() }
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
