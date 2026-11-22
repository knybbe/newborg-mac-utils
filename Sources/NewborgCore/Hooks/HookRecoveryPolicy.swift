import Foundation

/// What prompted a supervisor pass.
public enum HookTrigger: String, Sendable, CaseIterable {
    case timer, wake, screensWake, session, screens

    /// Wake, session and screen notifications: the moments OS hooks typically die. They may cut an
    /// active backoff short (once per backoff period).
    public var isSystemEvent: Bool { self != .timer }
}

public enum HookHealth: Equatable, Sendable {
    case healthy
    case unhealthy(reason: String)
}

/// Pure reinstall throttle for `HookSupervisor`, one state per hook. Times are monotonic seconds.
///
/// * Rate limit: at most `maxReinstalls` reinstalls per hook in any `window` seconds, for every
///   trigger (a flapping display cannot cause a reinstall storm).
/// * Backoff: after `n` consecutive failed reinstalls the hook waits
///   `min(maxBackoff, baseBackoff * 2^(n-1))` seconds before the next attempt.
/// * A system-event trigger (wake, session, screens) may bypass the backoff once per backoff period.
/// * A healthy check or a successful reinstall clears the failure count and the backoff.
/// Non-finite times never allow a reinstall and never corrupt the state.
public struct HookRecoveryPolicy: Sendable, Equatable {
    public enum Decision: Equatable, Sendable {
        case allow
        /// The per-window reinstall budget is used up.
        case rateLimited
        /// Waiting out a backoff after failed reinstalls, until the given time.
        case backingOff(until: TimeInterval)
        /// The clock value was NaN or infinite.
        case invalidClock
    }

    public struct HookState: Equatable, Sendable {
        /// Times of reinstalls inside the current window, oldest first.
        public internal(set) var attempts: [TimeInterval] = []
        public internal(set) var consecutiveFailures = 0
        public internal(set) var backoffUntil = -TimeInterval.infinity
        public internal(set) var bypassAvailable = true
    }

    public var maxReinstalls: Int
    public var window: TimeInterval
    public var baseBackoff: TimeInterval
    public var maxBackoff: TimeInterval
    public private(set) var states: [Int: HookState] = [:]

    public init(maxReinstalls: Int = 10, window: TimeInterval = 60, baseBackoff: TimeInterval = 5,
                maxBackoff: TimeInterval = 300) {
        self.maxReinstalls = max(1, maxReinstalls)
        self.window = window.isFinite && window > 0 ? window : 60
        self.baseBackoff = baseBackoff.isFinite && baseBackoff >= 0 ? baseBackoff : 5
        self.maxBackoff = maxBackoff.isFinite && maxBackoff >= self.baseBackoff ? maxBackoff : max(self.baseBackoff, 300)
    }

    /// Backoff after `failures` consecutive failures (0 for none).
    public func backoff(afterFailures failures: Int) -> TimeInterval {
        guard failures > 0 else { return 0 }
        let exponent = Double(min(failures - 1, 30))
        return min(maxBackoff, baseBackoff * pow(2, exponent))
    }

    /// May `hook` be reinstalled now? `.allow` also consumes the backoff bypass when one was used.
    public mutating func decide(hook: Int, trigger: HookTrigger, now: TimeInterval) -> Decision {
        guard now.isFinite else { return .invalidClock }
        var s = states[hook] ?? HookState()
        defer { states[hook] = s }
        s.attempts.removeAll { now - $0 >= window } // a clock that went backwards keeps entries: conservative
        if s.attempts.count >= maxReinstalls { return .rateLimited }
        if now < s.backoffUntil {
            guard trigger.isSystemEvent, s.bypassAvailable else { return .backingOff(until: s.backoffUntil) }
            s.bypassAvailable = false
        }
        return .allow
    }

    /// Records the outcome of a reinstall that `decide` allowed.
    public mutating func recordReinstall(hook: Int, success: Bool, now: TimeInterval) {
        guard now.isFinite else { return }
        var s = states[hook] ?? HookState()
        s.attempts.append(now)
        if s.attempts.count > maxReinstalls * 2 { s.attempts.removeFirst(s.attempts.count - maxReinstalls * 2) }
        if success {
            s.consecutiveFailures = 0
            s.backoffUntil = -.infinity
            s.bypassAvailable = true
        } else {
            s.consecutiveFailures = min(s.consecutiveFailures + 1, 1_000)
            s.backoffUntil = now + backoff(afterFailures: s.consecutiveFailures)
            s.bypassAvailable = true // one bypass per backoff period
        }
        states[hook] = s
    }

    /// The hook checked healthy: forget failures and backoff (the rate-limit history stays).
    public mutating func recordHealthy(hook: Int) {
        guard var s = states[hook] else { return }
        s.consecutiveFailures = 0
        s.backoffUntil = -.infinity
        s.bypassAvailable = true
        states[hook] = s
    }

    public mutating func forget(hook: Int) { states[hook] = nil }
}
