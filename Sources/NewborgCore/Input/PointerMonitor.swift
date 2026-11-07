import AppKit

/// Listen-only global pointer/modifier events, shared by every module. Monitors are installed
/// only while someone subscribes; events are never consumed or synthesized.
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

    private init() {}

    public func subscribe(_ handler: @escaping Handler) -> UUID {
        let id = UUID()
        handlers[id] = handler
        if monitors.isEmpty { install() }
        return id
    }

    public func unsubscribe(_ id: UUID?) {
        guard let id else { return }
        handlers[id] = nil
        if handlers.isEmpty { uninstall() }
    }

    public var isInstalled: Bool { !monitors.isEmpty }

    public static func globalTopLeft(_ p: NSPoint = NSEvent.mouseLocation) -> CGPoint {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGPoint(x: p.x, y: primaryHeight - p.y)
    }

    private func install() {
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .flagsChanged, .keyDown]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.dispatch(e) }) {
            monitors.append(g)
        }
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown], handler: { [weak self] e in
            self?.dispatch(e)
            return e
        }) {
            monitors.append(l)
        }
    }

    private func uninstall() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    private func dispatch(_ e: NSEvent) {
        let kind: Kind
        switch e.type {
        case .leftMouseDown: kind = .down
        case .leftMouseDragged: kind = .dragged
        case .leftMouseUp: kind = .up
        case .flagsChanged: kind = .flags
        case .keyDown:
            guard e.keyCode == 53 else { return } // Escape only; no other keys are inspected.
            kind = .escape
        default: return
        }
        let ev = Event(kind: kind, location: Self.globalTopLeft(), modifiers: e.modifierFlags.intersection(.deviceIndependentFlagsMask))
        for h in handlers.values { h(ev) }
    }
}
