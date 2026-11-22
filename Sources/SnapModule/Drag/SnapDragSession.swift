import CoreGraphics
import Foundation

/// The flags behind `SnapDragController`, free of AppKit UI and AX so they can be tested.
/// A value type owned by the main-actor controller. Times are monotonic seconds passed in by the caller.
///
/// Every exit path (`cancel()`, a stale or lost read) clears the in-flight AX read, so one read
/// that completes after mouse-up can never block later drags.
struct SnapDragSession: Sendable {
    enum Phase: Equatable, Sendable {
        /// No button press being tracked.
        case idle
        /// Mouse-down seen; the window under the pointer is still being resolved.
        case pressed
        /// Window known; waiting for an AX read showing it moved.
        case tracking
        /// The window is being moved: zones are previewed and committed on mouse-up.
        case confirmed
    }

    /// One AX frame read. Matched by identity on completion.
    struct ReadTicket: Equatable, Sendable {
        let generation: Int
        let startedAt: TimeInterval
        let serial: Int
        /// The previous read never completed within `readTimeout` and was given up.
        let replacesLostRead: Bool
    }

    enum ReadOutcome: Equatable, Sendable { case moved, unchanged, resized, failed }

    enum ReadAction: Equatable, Sendable {
        /// Stale ticket or session: nothing to do.
        case ignored
        /// Window not moved yet; keep tracking.
        case none
        /// Became `.confirmed`: start drag monitoring and show zones.
        case confirm
        /// A resize, not a move: forget the window for this press.
        case dropWindow
        /// The window could not be read: cancel the session.
        case cancel
    }

    enum StuckReason: String, Sendable { case noButton, timeout }

    /// An in-flight read older than this is considered lost.
    static let readTimeout: TimeInterval = 1.0
    /// At most ~30 AX reads per second.
    static let readInterval: TimeInterval = 0.033
    /// No real drag lasts this long.
    static let maxSessionAge: TimeInterval = 120
    /// A press with the button reported up only counts as stuck once pointer events have been quiet this
    /// long (synthesized drags, e.g. three-finger drag, may not show in the button state).
    static let buttonUpGrace: TimeInterval = 2.0

    private(set) var generation = 0
    private(set) var phase: Phase = .idle
    private(set) var inFlight: ReadTicket?
    private(set) var sessionStart: TimeInterval?
    private var lastRead = -TimeInterval.infinity
    private var lastActivity = -TimeInterval.infinity
    private var serial = 0

    var isConfirmed: Bool { phase == .confirmed }

    /// Starts a press. Returns the generation the window lookup must quote.
    mutating func begin(now: TimeInterval) -> Int {
        cancel()
        phase = .pressed
        sessionStart = now
        lastActivity = now
        return generation
    }

    /// The window under the press was found. False if the press is gone or superseded.
    mutating func windowResolved(gen: Int) -> Bool {
        guard gen == generation, phase == .pressed else { return false }
        phase = .tracking
        return true
    }

    /// Records pointer activity (drag events) for `isStuck`.
    mutating func noteActivity(now: TimeInterval) { lastActivity = now }

    /// A ticket for a new AX read, or nil if not tracking, a read is in flight (and not yet lost) or
    /// the last read was too recent.
    mutating func shouldStartRead(now: TimeInterval) -> ReadTicket? {
        guard phase == .tracking else { return nil }
        var lost = false
        if let r = inFlight {
            guard now - r.startedAt >= Self.readTimeout else { return nil }
            lost = true
        }
        guard now - lastRead > Self.readInterval else { return nil }
        serial += 1
        let t = ReadTicket(generation: generation, startedAt: now, serial: serial, replacesLostRead: lost)
        inFlight = t
        lastRead = now
        return t
    }

    /// A read finished. Always releases the in-flight slot if this is the current read; applies the
    /// outcome only to the same, still-tracking session.
    mutating func readCompleted(ticket: ReadTicket, outcome: ReadOutcome) -> ReadAction {
        if inFlight == ticket { inFlight = nil }
        guard ticket.generation == generation, phase == .tracking else { return .ignored }
        switch outcome {
        case .unchanged: return .none
        case .moved: phase = .confirmed; return .confirm
        case .resized: phase = .idle; sessionStart = nil; return .dropWindow
        case .failed: cancel(); return .cancel
        }
    }

    /// Ends the session: bumps the generation and clears the window, confirmation and in-flight read.
    mutating func cancel() {
        generation += 1
        phase = .idle
        inFlight = nil
        sessionStart = nil
    }

    /// Why a non-idle session is evidently stale (missed mouse-up, or far too old), or nil.
    func stuckReason(now: TimeInterval, leftButtonDown: Bool) -> StuckReason? {
        guard phase != .idle else { return nil }
        if let s = sessionStart, now - s > Self.maxSessionAge { return .timeout }
        if !leftButtonDown, now - lastActivity > Self.buttonUpGrace { return .noButton }
        return nil
    }

    func isStuck(now: TimeInterval, leftButtonDown: Bool) -> Bool {
        stuckReason(now: now, leftButtonDown: leftButtonDown) != nil
    }

    /// Classifies a frame read against the frame at mouse-down: a move changes only the origin.
    static func outcome(start: CGRect, current: CGRect?) -> ReadOutcome {
        guard let current else { return .failed }
        if current.size != start.size { return .resized }
        return current.origin != start.origin ? .moved : .unchanged
    }
}
