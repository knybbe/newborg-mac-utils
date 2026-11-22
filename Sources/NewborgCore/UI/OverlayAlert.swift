import AppKit

/// Something whose mouse hit-testing can be switched off (an `NSWindow`; a fake in tests).
@MainActor
public protocol MouseEventIgnoring: AnyObject {
    var ignoresMouseEvents: Bool { get set }
}

extension NSWindow: MouseEventIgnoring {}

/// Presents an app-modal `NSAlert` on top of Newborg's own high-level overlay windows.
///
/// A standard alert lives at `.modalPanel` (8). A full-screen overlay at `.statusBar` (25) or higher
/// covers it: the alert can still become key (Return works) but every click lands on the overlay.
/// The fix is to lift the alert above all overlays and make the overlays click-through while it runs.
@MainActor
public enum OverlayAlert {
    /// A level strictly above every overlay, and never below `.popUpMenu`.
    nonisolated public static func alertLevel(above overlays: [NSWindow.Level]) -> NSWindow.Level {
        let top = overlays.map(\.rawValue).max() ?? NSWindow.Level.normal.rawValue
        return NSWindow.Level(rawValue: max(top + 1, NSWindow.Level.popUpMenu.rawValue))
    }

    /// Makes `windows` ignore the mouse for the duration of `body`, then restores each previous value,
    /// also when `body` throws.
    public static func withClickThrough<T>(_ windows: [MouseEventIgnoring], _ body: () throws -> T) rethrows -> T {
        let saved = windows.map { ($0, $0.ignoresMouseEvents) }
        windows.forEach { $0.ignoresMouseEvents = true }
        defer { saved.forEach { w, old in w.ignoresMouseEvents = old } }
        return try body()
    }

    /// Origin that centers `size` in `frame` (AppKit bottom-left coordinates).
    nonisolated public static func centeredOrigin(for size: CGSize, in frame: CGRect) -> CGPoint {
        CGPoint(x: (frame.midX - size.width / 2).rounded(), y: (frame.midY - size.height / 2).rounded())
    }

    /// Runs `alert` modally above `overlays`, centered on `screen` (defaults to the first overlay's screen).
    @discardableResult
    public static func runModal(_ alert: NSAlert, above overlays: [NSWindow], on screen: NSScreen? = nil) -> NSApplication.ModalResponse {
        let level = alertLevel(above: overlays.map(\.level))
        let target = screen ?? overlays.lazy.compactMap(\.screen).first ?? NSScreen.main
        alert.layout()
        let w = alert.window
        let targetFrame = target?.visibleFrame
        let place: @MainActor @Sendable () -> Void = {
            w.level = level
            w.collectionBehavior.formUnion([.fullScreenAuxiliary, .moveToActiveSpace])
            if let targetFrame { w.setFrameOrigin(centeredOrigin(for: w.frame.size, in: targetFrame)) }
            w.makeKeyAndOrderFront(nil)
        }
        return withClickThrough(overlays) { () -> NSApplication.ModalResponse in
            place()
            // NSAlert may reposition/relevel its window as the modal session starts; reapply on the
            // first pass of the modal run loop (the main run loop, so runOnMain runs synchronously).
            RunLoop.main.perform(inModes: [.modalPanel]) { runOnMain { if w.isVisible { place() } } }
            return alert.runModal()
        }
    }
}
