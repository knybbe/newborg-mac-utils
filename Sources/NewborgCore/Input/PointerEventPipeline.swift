import AppKit

/// The policy behind `PointerMonitor`, free of event taps and monitors so it can be soak-tested:
/// maps raw events to `PointerMonitor.Event`s, re-enables a disabled drag-session tap, and drops the
/// second copy of an event seen by more than one source (tap, local or global monitor). Main actor
/// only (it is owned by `PointerMonitor` and holds its callbacks); every step is O(1).
@MainActor
final class PointerEventPipeline {
    enum Source: Sendable { case tap, local, global }

    /// Re-enables the event tap. Called synchronously from the tap callback.
    var reenableTap: () -> Void
    /// Live modifier state (`NSEvent.modifierFlags`), consulted only when a mouse event carries none.
    var liveModifiers: () -> NSEvent.ModifierFlags
    /// Current pointer location (global, top-left) for keyboard-originated events.
    var currentLocation: () -> CGPoint
    /// Receives each accepted event exactly once.
    var sink: (PointerMonitor.Event) -> Void

    private struct Key: Equatable, Sendable { var kind: PointerMonitor.Kind; var timestamp: UInt64 }
    /// Recently delivered events. Copies of one event from different sources arrive within a few
    /// events of each other, so a small ring is enough.
    private var recent: [Key?]
    private var cursor = 0

    init(reenableTap: @escaping () -> Void = {},
         liveModifiers: @escaping () -> NSEvent.ModifierFlags = { NSEvent.modifierFlags },
         currentLocation: @escaping () -> CGPoint = { PointerMonitor.globalTopLeft() },
         dedupeWindow: Int = 32,
         sink: @escaping (PointerMonitor.Event) -> Void = { _ in }) {
        self.reenableTap = reenableTap
        self.liveModifiers = liveModifiers
        self.currentLocation = currentLocation
        self.sink = sink
        recent = Array(repeating: nil, count: max(1, dedupeWindow))
    }

    /// macOS disables a tap on callback timeout or user input; both must be undone at once.
    nonisolated static func mustReenable(_ type: CGEventType) -> Bool {
        type == .tapDisabledByTimeout || type == .tapDisabledByUserInput
    }

    nonisolated static func kind(for type: CGEventType, keyCode: Int64) -> PointerMonitor.Kind? {
        switch type {
        case .leftMouseDown: return .down
        case .leftMouseDragged: return .dragged
        case .leftMouseUp: return .up
        case .flagsChanged: return .flags
        case .keyDown: return keyCode == 53 ? .escape : nil // Escape only; no other keys are inspected.
        default: return nil
        }
    }

    /// Modifiers from the event itself. A mouse event with no flags falls back to the live state,
    /// never to a cached value.
    nonisolated static func modifiers(eventFlags: NSEvent.ModifierFlags, kind: PointerMonitor.Kind,
                          live: () -> NSEvent.ModifierFlags) -> NSEvent.ModifierFlags {
        let flags = eventFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.isEmpty, kind.isMouse else { return flags }
        return live().intersection(.deviceIndependentFlagsMask)
    }

    /// Feeds one raw event. `flags` uses the shared CGEventFlags / NSEvent.ModifierFlags bit layout.
    /// `timestamp` is the CGEvent timestamp (0 = unknown, never deduplicated).
    /// Returns true if the event was delivered to `sink`.
    @discardableResult
    func ingest(type: CGEventType, timestamp: UInt64, location: CGPoint?, flags: UInt64, keyCode: Int64 = 0,
                source: Source) -> Bool {
        if Self.mustReenable(type) {
            reenableTap()
            return false
        }
        guard let kind = Self.kind(for: type, keyCode: keyCode) else { return false }
        if timestamp != 0 {
            let key = Key(kind: kind, timestamp: timestamp)
            if recent.contains(key) { return false }
            recent[cursor] = key
            cursor = (cursor + 1) % recent.count
        }
        let mods = Self.modifiers(eventFlags: NSEvent.ModifierFlags(rawValue: UInt(truncatingIfNeeded: flags)),
                                  kind: kind, live: liveModifiers)
        sink(PointerMonitor.Event(kind: kind, location: (kind.isMouse ? location : nil) ?? currentLocation(), modifiers: mods))
        return true
    }
}

extension PointerMonitor.Kind {
    var isMouse: Bool { self == .down || self == .dragged || self == .up }
}
