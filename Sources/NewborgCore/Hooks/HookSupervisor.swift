import AppKit
import os

/// An OS hook (event tap, monitor, observer, callback, hot key) that can silently die and be
/// reinstalled. All calls arrive on the main actor from `HookSupervisor`.
@MainActor
public protocol SupervisedHook: AnyObject {
    /// Short stable name for logs, e.g. "pointer-monitor".
    var hookName: String { get }
    /// Whether the hook wants the periodic (5 s) timer pass. Hooks that only care about wake /
    /// session / screen notifications return false, so they alone never keep a timer running.
    var wantsTimerChecks: Bool { get }
    /// Cheap check (no allocation-heavy work): is the hook still delivering?
    func checkHealth(_ trigger: HookTrigger) -> HookHealth
    /// Replaces or re-enables the hook. Returns true when it is healthy afterwards.
    @discardableResult
    func reinstall(_ trigger: HookTrigger, reason: String) -> Bool
    /// Called once per pass after every hook was checked (and reinstalled if needed).
    func supervisorPassFinished(_ trigger: HookTrigger)
}

extension SupervisedHook {
    public var wantsTimerChecks: Bool { true }
    public func supervisorPassFinished(_ trigger: HookTrigger) {}
}

public struct HookToken: Hashable, Sendable {
    public let id: Int
}

/// The one place that keeps OS hooks alive. While at least one hook is registered it owns ONE
/// repeating timer (5 s, generous tolerance, only while some hook wants timer checks) and ONE set
/// of wake / screens-wake / session / screen-parameter observers. On each trigger it asks every
/// live hook for its health and reinstalls unhealthy ones, throttled by `HookRecoveryPolicy`.
/// Hooks are held weakly; a deallocated hook is dropped on the next pass.
@MainActor
public final class HookSupervisor {
    public static let shared = HookSupervisor()

    /// Posted on the main thread after every wake / session / screen pass (never on timer ticks, to
    /// keep the idle path allocation-free). `userInfo["trigger"]` is the `HookTrigger` raw value.
    nonisolated public static let passNotification = Notification.Name("fi.iki.kny.NewborgMacUtils.HookSupervisor.pass")

    nonisolated public static let checkInterval: TimeInterval = 5
    nonisolated public static let checkTolerance: TimeInterval = 2.5 // 50%: lets macOS coalesce wake-ups

    /// Stops a running timer or observer set.
    public typealias Stop = @MainActor () -> Void
    /// Creation of the timer and observers, injectable for tests.
    public struct Environment {
        public var startTimer: @MainActor (_ interval: TimeInterval, _ tolerance: TimeInterval,
                                           _ fire: @escaping @MainActor @Sendable () -> Void) -> Stop
        public var startObservers: @MainActor (_ fire: @escaping @MainActor @Sendable (HookTrigger) -> Void) -> Stop
        public var now: @MainActor () -> TimeInterval

        public init(startTimer: @escaping @MainActor (TimeInterval, TimeInterval, @escaping @MainActor @Sendable () -> Void) -> Stop,
                    startObservers: @escaping @MainActor (@escaping @MainActor @Sendable (HookTrigger) -> Void) -> Stop,
                    now: @escaping @MainActor () -> TimeInterval) {
            self.startTimer = startTimer
            self.startObservers = startObservers
            self.now = now
        }

        public static var live: Environment {
            Environment(
                startTimer: { interval, tolerance, fire in
                    let t = Timer(timeInterval: interval, repeats: true) { _ in runOnMain(fire) }
                    t.tolerance = tolerance
                    RunLoop.main.add(t, forMode: .common)
                    return { t.invalidate() }
                },
                startObservers: { fire in
                    let ws = NSWorkspace.shared.notificationCenter
                    let nc = NotificationCenter.default
                    let watched: [(NotificationCenter, Notification.Name, HookTrigger)] = [
                        (ws, NSWorkspace.didWakeNotification, .wake),
                        (ws, NSWorkspace.screensDidWakeNotification, .screensWake),
                        (ws, NSWorkspace.sessionDidBecomeActiveNotification, .session),
                        (nc, NSApplication.didChangeScreenParametersNotification, .screens),
                    ]
                    var tokens: [(NotificationCenter, NSObjectProtocol)] = []
                    for (center, name, trigger) in watched {
                        let o = center.addObserver(forName: name, object: nil, queue: .main) { _ in
                            runOnMain { fire(trigger) }
                        }
                        tokens.append((center, o))
                    }
                    return { for (center, o) in tokens { center.removeObserver(o) } }
                },
                now: { ProcessInfo.processInfo.systemUptime })
        }
    }

    private struct Entry {
        let id: Int
        weak var hook: SupervisedHook?
    }

    private let env: Environment
    /// Registered hooks in registration (id) order. Rebuilt only on register / unregister / prune,
    /// so a timer tick walks it without sorting or allocating.
    private var entries: [Entry] = []
    private var nextId = 1
    private var stopTimer: Stop?
    private var stopObservers: Stop?
    private var inPass = false
    public private(set) var policy: HookRecoveryPolicy
    private let log = Logger(subsystem: "fi.iki.kny.NewborgMacUtils", category: "hooks")

    public init(environment: Environment = .live, policy: HookRecoveryPolicy = HookRecoveryPolicy()) {
        env = environment
        self.policy = policy
    }

    // MARK: Registration

    /// Registers `hook` (weakly). Registering the same object again returns its existing token.
    @discardableResult
    public func register(_ hook: SupervisedHook) -> HookToken {
        if let existing = entries.first(where: { $0.hook === hook }) { return HookToken(id: existing.id) }
        let id = nextId
        nextId += 1
        entries.append(Entry(id: id, hook: hook))
        updateScheduling()
        return HookToken(id: id)
    }

    /// Unregisters a hook. nil and unknown tokens are ignored.
    public func unregister(_ token: HookToken?) {
        guard let token, let i = entries.firstIndex(where: { $0.id == token.id }) else { return }
        entries.remove(at: i)
        policy.forget(hook: token.id)
        updateScheduling()
    }

    /// Call when a hook's `wantsTimerChecks` may have changed.
    public func hookStateChanged() { updateScheduling() }

    public var registeredCount: Int { entries.reduce(0) { $0 + ($1.hook == nil ? 0 : 1) } }
    public var isTimerRunning: Bool { stopTimer != nil }
    public var areObserversInstalled: Bool { stopObservers != nil }

    // MARK: Passes

    /// One supervision pass. Public so tests (and diagnostics) can drive it.
    public func runPass(_ trigger: HookTrigger) {
        guard !inPass else { return } // a reinstall that posts a screen change must not recurse
        inPass = true
        defer { inPass = false }
        let timer = trigger == .timer
        // Walk a snapshot of the stored array (copy-on-write: no copy unless a hook (un)registers
        // during the pass). Timer ticks only visit hooks that asked for them; no sorting, no
        // arrays, no strings on the healthy path.
        let snapshot = entries
        var sawDead = false
        var reinstalled = false
        for e in snapshot {
            guard let hook = e.hook else { sawDead = true; continue }
            guard !timer || hook.wantsTimerChecks else { continue }
            guard case .unhealthy(let reason) = hook.checkHealth(trigger) else {
                policy.recordHealthy(hook: e.id)
                continue
            }
            let name = hook.hookName
            let why = trigger.rawValue
            let now = env.now()
            switch policy.decide(hook: e.id, trigger: trigger, now: now) {
            case .allow:
                let ok = hook.reinstall(trigger, reason: reason)
                policy.recordReinstall(hook: e.id, success: ok, now: now)
                reinstalled = true
                if ok {
                    log.notice("\(name, privacy: .public) reinstalled (trigger: \(why, privacy: .public), reason: \(reason, privacy: .public))")
                } else {
                    log.error("\(name, privacy: .public) reinstall failed (trigger: \(why, privacy: .public), reason: \(reason, privacy: .public))")
                }
            case .rateLimited:
                log.debug("\(name, privacy: .public) reinstall rate-limited (reason: \(reason, privacy: .public))")
            case .backingOff:
                log.debug("\(name, privacy: .public) reinstall backing off (reason: \(reason, privacy: .public))")
            case .invalidClock:
                break
            }
        }
        // wantsTimerChecks is re-read here; a hook that just stopped wanting ticks (a hot key that
        // registered on retry) skips its pass-finished call, which no such hook implements.
        for e in snapshot {
            guard let hook = e.hook else { sawDead = true; continue }
            guard !timer || hook.wantsTimerChecks else { continue }
            hook.supervisorPassFinished(trigger)
        }
        if !timer {
            NotificationCenter.default.post(name: Self.passNotification, object: self,
                                            userInfo: ["trigger": trigger.rawValue])
        }
        // Scheduling only changes when hooks come or go, a reinstall may have changed a hook's
        // wantsTimerChecks (e.g. a hot key that registered on retry), or on event passes.
        let pruned = sawDead ? pruneDeadHooks() : false
        if pruned || reinstalled || !timer { updateScheduling() }
    }

    @discardableResult
    private func pruneDeadHooks() -> Bool {
        var any = false
        entries.removeAll { e in
            guard e.hook == nil else { return false }
            policy.forget(hook: e.id)
            any = true
            return true
        }
        return any
    }

    /// Timer only while some live hook wants timer checks; observers while any hook is registered.
    private func updateScheduling() {
        let live = entries.compactMap { $0.hook }
        if live.isEmpty {
            stopObservers?(); stopObservers = nil
        } else if stopObservers == nil {
            stopObservers = env.startObservers { [weak self] trigger in self?.runPass(trigger) }
        }
        if live.contains(where: { $0.wantsTimerChecks }) {
            if stopTimer == nil {
                stopTimer = env.startTimer(Self.checkInterval, Self.checkTolerance) { [weak self] in self?.runPass(.timer) }
            }
        } else {
            stopTimer?(); stopTimer = nil
        }
    }
}
