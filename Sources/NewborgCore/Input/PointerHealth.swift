import Foundation

/// When `PointerMonitor` should replace its idle monitors. Pure, so the watchdog's decision can be
/// tested without AppKit. All times are monotonic seconds on one clock (`ProcessInfo.systemUptime`);
/// "since" values come from `CGEventSource.secondsSinceLastEventType` and are converted with `now - since`.
struct PointerHealthPolicy: Sendable {
    /// Watchdog period and timer tolerance (the `HookSupervisor` timer). A check is one
    /// `CGEventSource` read and a compare.
    static let checkInterval: TimeInterval = HookSupervisor.checkInterval
    static let checkTolerance: TimeInterval = HookSupervisor.checkTolerance
    /// How much more recent the system's last event must be than ours before the monitor counts as deaf.
    /// Absorbs clock skew between the two readings.
    static let slack: TimeInterval = 1.0
    /// Events younger than this may still be queued for delivery to our monitor; never judge them.
    static let deliveryGrace: TimeInterval = 0.5

    enum Reason: String, Sendable {
        case deafFlags = "deaf-flags", wake, session, screens
    }

    /// Returns why the idle monitors must be reinstalled, or nil if they look healthy.
    ///
    /// The monitor is deaf when the system saw a modifier change after the monitor was installed (and
    /// long enough ago to have been delivered) but we have seen none within `slack` of it. Modifier
    /// changes reach the global monitor (other apps) or the local one (Newborg), so every one counts.
    /// Mouse-downs are deliberately not judged: clicks in Newborg's own non-activating windows (the
    /// status item, popover, title-bar strip) reach no idle mouse hook by design, so they would read
    /// as false alarms. A monitor deaf to mouse-downs is deaf to modifiers too (one registration).
    static func needsReinstall(now: TimeInterval, ourLastFlags: TimeInterval?, systemSinceFlags: TimeInterval,
                               installedAt: TimeInterval) -> Reason? {
        missed(now: now, ours: ourLastFlags, systemSince: systemSinceFlags, floor: installedAt) ? .deafFlags : nil
    }

    private static func missed(now: TimeInterval, ours: TimeInterval?, systemSince: TimeInterval,
                               floor: TimeInterval) -> Bool {
        // "Never" is reported as a huge or invalid value.
        guard systemSince.isFinite, systemSince >= deliveryGrace else { return false }
        let systemLast = now - systemSince
        guard systemLast > floor else { return false }
        guard let ours else { return true }
        return systemLast > ours + slack
    }
}
