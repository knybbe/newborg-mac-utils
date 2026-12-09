import AppKit
import NewborgCore
import os

/// Modifier-drag snapping. Listens (never consumes) to pointer events, confirms that a window is
/// really being moved by watching its AX origin, previews the zone union under the pointer and
/// commits exactly that rectangle on mouse-up while the modifier is still held.
/// Session flags live in `SnapDragSession`; as a `HookSupervisor` hook it resets a stuck session on
/// wake/session/screen passes and on timer ticks while a session is open (idle ticks skip it).
@MainActor
final class SnapDragController {
    private let store: LayoutStore
    private let settings: SettingsStore
    private var token: UUID?
    private var hookToken: HookToken?
    private let axQueue = DispatchQueue(label: "fi.iki.kny.NewborgMacUtils.snap-ax", qos: .userInteractive)
    private let log = Logger(subsystem: "fi.iki.kny.NewborgMacUtils", category: "snap")
    private let clock: @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    // Session state (main thread).
    private var session = SnapDragSession()
    private var window: AXWindow?
    private var startFrame: CGRect?
    private var overlay: SnapOverlayWindow?
    private var overlayDisplayId: CGDirectDisplayID?
    private var display: DisplayInfo?
    private var layout: ZoneLayout?
    private var selector = ZoneSelector(band: 24, hysteresis: 6)
    private var selection: ZoneSelection?
    private let toast = SnapToast()

    init(store: LayoutStore, settings: SettingsStore) {
        self.store = store
        self.settings = settings
    }

    var isActive: Bool { token != nil }

    func start() {
        guard token == nil else { return }
        token = PointerMonitor.shared.subscribe { [weak self] in self?.handle($0) }
        hookToken = HookSupervisor.shared.register(self)
    }

    func stop() {
        PointerMonitor.shared.unsubscribe(token)
        token = nil
        HookSupervisor.shared.unregister(hookToken)
        hookToken = nil
        cancel()
    }

    func cancel() {
        session.cancel()
        window = nil; startFrame = nil; selection = nil
        selector.reset()
        hideOverlay()
        // Drag-only hooks never outlive the drag (cancel runs on Escape, mouse-up, stop and every new click).
        PointerMonitor.shared.endDragMonitoring()
    }

    private var modifier: NSEvent.ModifierFlags { settings.settings.snapModifier.flag }

    private func handle(_ e: PointerMonitor.Event) {
        switch e.kind {
        case .down: begin(at: e.location)
        case .dragged: dragged(to: e.location, modifiers: e.modifiers)
        case .flags: modifiersChanged(e.modifiers, at: e.location)
        case .up: finish(at: e.location, modifiers: e.modifiers)
        case .escape: cancel()
        }
    }

    /// Drops a session the watchdog finds stale (missed mouse-up, or absurdly old).
    private func healthCheck() {
        let down = CGEventSource.buttonState(.combinedSessionState, button: .left)
        guard let reason = session.stuckReason(now: clock(), leftButtonDown: down) else { return }
        log.notice("Stuck snap state reset (reason: \(reason.rawValue, privacy: .public))")
        cancel()
    }

    private func begin(at p: CGPoint) {
        cancel()
        guard AXIsProcessTrusted() else { return }
        let gen = session.begin(now: clock())
        axQueue.async { [weak self] in
            guard self != nil, let w = AXWindow.at(p), w.isSnappable, let f = w.frame else { return }
            asyncOnMain { [weak self] in
                guard let self, self.session.windowResolved(gen: gen) else { return }
                self.window = w
                self.startFrame = f
            }
        }
    }

    private func dragged(to p: CGPoint, modifiers: NSEvent.ModifierFlags) {
        let now = clock()
        session.noteActivity(now: now)
        guard let w = window, let start = startFrame else { return }
        if session.isConfirmed { update(at: p, modifiers: modifiers); return }
        // Confirm a move (origin changes, size does not), at most ~30 AX reads per second.
        guard let ticket = session.shouldStartRead(now: now) else { return }
        if ticket.replacesLostRead { log.notice("Lost AX read (reason: timeout); starting a new one") }
        axQueue.async { [weak self] in
            guard self != nil else { return }
            let f = w.frame
            asyncOnMain { [weak self] in
                guard let self else { return }
                switch self.session.readCompleted(ticket: ticket, outcome: SnapDragSession.outcome(start: start, current: f)) {
                case .ignored, .none: break
                case .dropWindow: self.window = nil; self.startFrame = nil // a resize, not a move
                case .cancel: self.cancel()
                case .confirm:
                    // From here until cancel(), also watch mouse events the overlay may make local.
                    PointerMonitor.shared.beginDragMonitoring()
                    self.update(at: p, modifiers: modifiers)
                }
            }
        }
    }

    private func modifiersChanged(_ m: NSEvent.ModifierFlags, at p: CGPoint) {
        guard session.isConfirmed else { return }
        update(at: p, modifiers: m)
    }

    private func update(at p: CGPoint, modifiers: NSEvent.ModifierFlags) {
        guard modifiers.contains(modifier) else { selection = nil; selector.reset(); hideOverlay(); return }
        guard let d = DisplayInventory.display(containing: p) else { hideOverlay(); return }
        if d.displayId != overlayDisplayId {
            hideOverlay()
            display = d
            layout = store.activeLayout(for: d).flatMap { $0.fits(in: d.geometry.usablePixelRect) ? $0 : nil }
            selector.reset()
            guard let layout else { return }
            let o = SnapOverlayWindow(display: d)
            o.zoneView.zones = layout.zones
            o.zoneView.showDimensions = settings.settings.showSnapDimensions
            o.orderFrontRegardless()
            overlay = o
            overlayDisplayId = d.displayId
        }
        guard let layout, let d = display else { return }
        selector.band = d.geometry.pixels(forPoints: 12)
        selector.hysteresis = d.geometry.pixels(forPoints: 3)
        selection = selector.select(at: d.geometry.pixelPoint(for: p), in: layout.zones)
        overlay?.zoneView.selection = selection
    }

    private func hideOverlay() {
        overlay?.orderOut(nil)
        overlay = nil
        overlayDisplayId = nil
        layout = nil
        display = nil
    }

    private func finish(at p: CGPoint, modifiers: NSEvent.ModifierFlags) {
        defer { cancel() }
        guard session.isConfirmed, modifiers.contains(modifier), let w = window, let sel = selection, let d = display else { return }
        // Zone → points, limited to the usable area (menu bar and Dock excluded).
        let visible = d.geometry.usableLogicalFrame
        let target = SnapFrameMath.clamp(d.geometry.globalRect(for: sel.rect), to: visible)
        // Let the window server finish the drag, then apply once and read back.
        let q = axQueue, settle = Self.settleDelay
        q.asyncAfter(deadline: .now() + 0.05) {
            guard w.isAlive else { return }
            let first = w.setFrame(target, within: visible)
            // One settle check (a one-shot dispatch, no timer): some apps restore their old size a
            // moment after the write, or the end of the drag moves the window again. Apply once more
            // if the frame drifted away from a target it had reached.
            q.asyncAfter(deadline: .now() + settle) { [weak self] in
                guard self != nil else { return }
                let settled = w.frame
                let final = SnapFrameMath.drifted(settled: settled, firstReadBack: first, target: target)
                    ? w.setFrame(target, within: visible) : (settled ?? first)
                asyncOnMain { [weak self] in
                    guard let self else { return }
                    if let final, abs(final.width - target.width) > 1 || abs(final.height - target.height) > 1 {
                        let px = d.geometry.pixelRect(for: final)
                        self.toast.show("This app limits its size to \(px.width) × \(px.height) px", near: p)
                    } else if final == nil {
                        self.toast.show("This window can’t be moved", near: p)
                    }
                }
            }
        }
    }

    /// How long after the write the frame is read again (on the AX queue, once per snap).
    nonisolated static let settleDelay: TimeInterval = 0.15
}

extension SnapDragController: SupervisedHook {
    var hookName: String { "snap-drag-session" }
    /// Only an open session can go stale; read on every tick, so no state-change call is needed
    /// (PointerMonitor keeps the timer running while snapping is on).
    var wantsTimerChecks: Bool { session.phase != .idle }
    /// The session is not an OS hook; stuck-state recovery runs unthrottled in `supervisorPassFinished`.
    func checkHealth(_ trigger: HookTrigger) -> HookHealth { .healthy }
    @discardableResult
    func reinstall(_ trigger: HookTrigger, reason: String) -> Bool { true }
    func supervisorPassFinished(_ trigger: HookTrigger) { healthCheck() }
}
