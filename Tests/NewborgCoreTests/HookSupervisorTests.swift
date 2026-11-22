import Foundation
import XCTest
@testable import NewborgCore

@MainActor
final class HookSupervisorTests: XCTestCase {
    @MainActor
    private final class FakeHook: SupervisedHook {
        let hookName: String
        var wantsTimerChecks: Bool
        var health: HookHealth = .healthy
        var reinstallResult: Bool = true
        var onReinstall: (@MainActor (HookTrigger, String) -> Void)?

        private(set) var healthChecks: [HookTrigger] = []
        private(set) var reinstalls: [(trigger: HookTrigger, reason: String)] = []
        private(set) var passFinishedTriggers: [HookTrigger] = []

        init(name: String, wantsTimerChecks: Bool = true) {
            self.hookName = name
            self.wantsTimerChecks = wantsTimerChecks
        }

        func checkHealth(_ trigger: HookTrigger) -> HookHealth {
            healthChecks.append(trigger)
            return health
        }

        @discardableResult
        func reinstall(_ trigger: HookTrigger, reason: String) -> Bool {
            reinstalls.append((trigger, reason))
            onReinstall?(trigger, reason)
            return reinstallResult
        }

        func supervisorPassFinished(_ trigger: HookTrigger) {
            passFinishedTriggers.append(trigger)
        }
    }

    @MainActor
    private final class Harness {
        var now: TimeInterval = 100.0
        var timerStarts = 0
        var timerStops = 0
        var observerStarts = 0
        var observerStops = 0
        var lastTimerInterval: TimeInterval?
        var lastTimerTolerance: TimeInterval?
        var timerFire: (@MainActor @Sendable () -> Void)?
        var observerFire: (@MainActor @Sendable (HookTrigger) -> Void)?

        func makeSupervisor(policy: HookRecoveryPolicy = HookRecoveryPolicy()) -> HookSupervisor {
            let env = HookSupervisor.Environment(
                startTimer: { interval, tolerance, fire in
                    self.timerStarts += 1
                    self.lastTimerInterval = interval
                    self.lastTimerTolerance = tolerance
                    self.timerFire = fire
                    return {
                        self.timerStops += 1
                        self.timerFire = nil
                    }
                },
                startObservers: { fire in
                    self.observerStarts += 1
                    self.observerFire = fire
                    return {
                        self.observerStops += 1
                        self.observerFire = nil
                    }
                },
                now: { self.now }
            )
            return HookSupervisor(environment: env, policy: policy)
        }
    }

    @MainActor
    private final class NotificationRecorder {
        var triggers: [String] = []
    }

    /// Idle-cost guard: timer ticks visit only hooks that want them and post no notification.
    func testTimerTickSkipsEventOnlyHooksAndPostsNothing() {
        let h = Harness()
        let sup = h.makeSupervisor()
        let recorder = NotificationRecorder()
        let token = NotificationCenter.default.addObserver(forName: HookSupervisor.passNotification, object: sup, queue: nil) { note in
            let trigger = note.userInfo?["trigger"] as? String
            runOnMain { if let trigger { recorder.triggers.append(trigger) } }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        let ticking = FakeHook(name: "ticking", wantsTimerChecks: true)
        let eventOnly = FakeHook(name: "event-only", wantsTimerChecks: false)
        sup.register(ticking)
        sup.register(eventOnly)

        sup.runPass(.timer)
        XCTAssertEqual(ticking.healthChecks, [.timer])
        XCTAssertTrue(eventOnly.healthChecks.isEmpty)
        XCTAssertTrue(eventOnly.passFinishedTriggers.isEmpty)
        XCTAssertTrue(recorder.triggers.isEmpty)

        sup.runPass(.wake)
        XCTAssertEqual(eventOnly.healthChecks, [.wake])
        XCTAssertEqual(recorder.triggers, [HookTrigger.wake.rawValue])
        XCTAssertGreaterThanOrEqual(HookSupervisor.checkTolerance, HookSupervisor.checkInterval * 0.5)
    }

    func testTimerAndObserversLifecycle() {
        let h = Harness()
        let sup = h.makeSupervisor()

        XCTAssertEqual(sup.registeredCount, 0)
        XCTAssertFalse(sup.isTimerRunning)
        XCTAssertFalse(sup.areObserversInstalled)
        XCTAssertEqual(h.timerStarts, 0)
        XCTAssertEqual(h.observerStarts, 0)

        let hookA = FakeHook(name: "hook-a", wantsTimerChecks: true)
        let tokenA = sup.register(hookA)

        XCTAssertEqual(sup.registeredCount, 1)
        XCTAssertTrue(sup.isTimerRunning)
        XCTAssertTrue(sup.areObserversInstalled)
        XCTAssertEqual(h.timerStarts, 1)
        XCTAssertEqual(h.observerStarts, 1)
        XCTAssertEqual(h.lastTimerInterval, HookSupervisor.checkInterval)
        XCTAssertEqual(h.lastTimerTolerance, HookSupervisor.checkTolerance)

        // Registering the same object twice returns the existing token without duplicating scheduling.
        let duplicateTokenA = sup.register(hookA)
        XCTAssertEqual(duplicateTokenA, tokenA)
        XCTAssertEqual(sup.registeredCount, 1)
        XCTAssertEqual(h.timerStarts, 1)
        XCTAssertEqual(h.observerStarts, 1)

        // Second hook shares the existing timer and observer set.
        let hookB = FakeHook(name: "hook-b", wantsTimerChecks: true)
        let tokenB = sup.register(hookB)
        XCTAssertEqual(sup.registeredCount, 2)
        XCTAssertEqual(h.timerStarts, 1)
        XCTAssertEqual(h.observerStarts, 1)

        // Unregistering nil or unknown token is a no-op.
        sup.unregister(nil)
        sup.unregister(HookToken(id: 99_999))
        XCTAssertEqual(sup.registeredCount, 2)
        XCTAssertEqual(h.timerStops, 0)
        XCTAssertEqual(h.observerStops, 0)

        // Unregistering first hook keeps timer & observers alive.
        sup.unregister(tokenA)
        XCTAssertEqual(sup.registeredCount, 1)
        XCTAssertTrue(sup.isTimerRunning)
        XCTAssertTrue(sup.areObserversInstalled)
        XCTAssertEqual(h.timerStops, 0)
        XCTAssertEqual(h.observerStops, 0)

        // Unregistering last hook tears down both timer and observers.
        sup.unregister(tokenB)
        XCTAssertEqual(sup.registeredCount, 0)
        XCTAssertFalse(sup.isTimerRunning)
        XCTAssertFalse(sup.areObserversInstalled)
        XCTAssertEqual(h.timerStops, 1)
        XCTAssertEqual(h.observerStops, 1)
    }

    func testTimerOnlyRunsWhenAHookWantsTimerChecks() {
        let h = Harness()
        let sup = h.makeSupervisor()

        let passive = FakeHook(name: "passive", wantsTimerChecks: false)
        let token = sup.register(passive)

        XCTAssertTrue(sup.areObserversInstalled)
        XCTAssertFalse(sup.isTimerRunning)
        XCTAssertEqual(h.observerStarts, 1)
        XCTAssertEqual(h.timerStarts, 0)

        passive.wantsTimerChecks = true
        sup.hookStateChanged()
        XCTAssertTrue(sup.isTimerRunning)
        XCTAssertEqual(h.timerStarts, 1)

        passive.wantsTimerChecks = false
        sup.hookStateChanged()
        XCTAssertFalse(sup.isTimerRunning)
        XCTAssertTrue(sup.areObserversInstalled)
        XCTAssertEqual(h.timerStops, 1)
        XCTAssertEqual(h.observerStops, 0)

        sup.unregister(token)
        XCTAssertFalse(sup.areObserversInstalled)
        XCTAssertEqual(h.observerStops, 1)
    }

    func testHealthyHookIsNotReinstalled() {
        let h = Harness()
        let sup = h.makeSupervisor()
        let hook = FakeHook(name: "healthy-hook")
        hook.health = .healthy
        sup.register(hook)

        h.timerFire?()
        h.observerFire?(.wake)

        XCTAssertEqual(hook.healthChecks, [.timer, .wake])
        XCTAssertTrue(hook.reinstalls.isEmpty)
        XCTAssertEqual(hook.passFinishedTriggers, [.timer, .wake])
    }

    func testUnhealthyHookIsReinstalledWithTriggerAndReason() {
        let h = Harness()
        let sup = h.makeSupervisor()
        let hook = FakeHook(name: "pointer-monitor")
        hook.health = .unhealthy(reason: "deaf-flags")
        hook.reinstallResult = true
        sup.register(hook)

        h.observerFire?(.screens)
        h.now += 1
        sup.runPass(.timer)

        XCTAssertEqual(hook.reinstalls.count, 2)
        XCTAssertEqual(hook.reinstalls[0].trigger, .screens)
        XCTAssertEqual(hook.reinstalls[0].reason, "deaf-flags")
        XCTAssertEqual(hook.reinstalls[1].trigger, .timer)
        XCTAssertEqual(hook.reinstalls[1].reason, "deaf-flags")
    }

    func testDeallocatedHookIsDroppedAndTearsDownResources() {
        let h = Harness()
        let sup = h.makeSupervisor()

        weak var weakHook: FakeHook?
        var transient: FakeHook? = FakeHook(name: "transient")
        weakHook = transient
        sup.register(transient!)
        XCTAssertEqual(sup.registeredCount, 1)
        XCTAssertTrue(sup.isTimerRunning)
        XCTAssertTrue(sup.areObserversInstalled)

        transient = nil
        XCTAssertNil(weakHook)

        // Weak entry is gone; next pass prunes it and tears down timer & observers.
        XCTAssertEqual(sup.registeredCount, 0)
        sup.runPass(.timer)

        XCTAssertFalse(sup.isTimerRunning)
        XCTAssertFalse(sup.areObserversInstalled)
        XCTAssertEqual(h.timerStops, 1)
        XCTAssertEqual(h.observerStops, 1)
        XCTAssertTrue(sup.policy.states.isEmpty)
    }

    func testBackoffAndSystemTriggerBypassRespected() {
        let h = Harness()
        let policy = HookRecoveryPolicy(maxReinstalls: 10, window: 60, baseBackoff: 5, maxBackoff: 40)
        let sup = h.makeSupervisor(policy: policy)
        let hook = FakeHook(name: "flaky")
        hook.health = .unhealthy(reason: "tap-dead")
        hook.reinstallResult = false
        sup.register(hook)

        // First attempt at t=100 fails -> backoff until 105.
        sup.runPass(.timer)
        XCTAssertEqual(hook.reinstalls.count, 1)

        // Still backing off at t=102 -> timer pass skips reinstall.
        h.now = 102
        sup.runPass(.timer)
        XCTAssertEqual(hook.reinstalls.count, 1)

        // System trigger (.wake) at t=102 bypasses backoff once; fails -> consecutiveFailures=2, backoff=10 -> until 112.
        sup.runPass(.wake)
        XCTAssertEqual(hook.reinstalls.count, 2)
        XCTAssertEqual(hook.reinstalls.last?.trigger, .wake)

        // Timer at t=111.9 still backing off.
        h.now = 111.9
        sup.runPass(.timer)
        XCTAssertEqual(hook.reinstalls.count, 2)

        // At t=112 backoff expires; reinstall succeeds and resets backoff.
        h.now = 112
        hook.reinstallResult = true
        sup.runPass(.timer)
        XCTAssertEqual(hook.reinstalls.count, 3)

        // Immediately unhealthy again at t=113 -> no backoff after previous success.
        h.now = 113
        sup.runPass(.timer)
        XCTAssertEqual(hook.reinstalls.count, 4)
    }

    func testFailingHookDoesNotStopOtherHooksFromBeingChecked() {
        let h = Harness()
        let policy = HookRecoveryPolicy(maxReinstalls: 2, window: 60, baseBackoff: 5, maxBackoff: 60)
        let sup = h.makeSupervisor(policy: policy)

        let failing = FakeHook(name: "always-failing")
        failing.health = .unhealthy(reason: "broken")
        failing.reinstallResult = false

        let recoverable = FakeHook(name: "recoverable")
        recoverable.health = .unhealthy(reason: "deaf")
        recoverable.reinstallResult = true

        let healthy = FakeHook(name: "healthy")
        healthy.health = .healthy

        sup.register(failing)
        sup.register(recoverable)
        sup.register(healthy)

        // Pass 1: failing fails, recoverable still reinstalls, healthy still checked, all get passFinished.
        sup.runPass(.timer)
        XCTAssertEqual(failing.reinstalls.count, 1)
        XCTAssertEqual(recoverable.reinstalls.count, 1)
        XCTAssertEqual(healthy.healthChecks, [.timer])
        XCTAssertEqual(failing.passFinishedTriggers, [.timer])
        XCTAssertEqual(recoverable.passFinishedTriggers, [.timer])
        XCTAssertEqual(healthy.passFinishedTriggers, [.timer])

        // Pass 2 (t=101): failing is backing off, recoverable still gets reinstalled, healthy still checked.
        h.now = 101
        sup.runPass(.timer)
        XCTAssertEqual(failing.reinstalls.count, 1)
        XCTAssertEqual(recoverable.reinstalls.count, 2)
        XCTAssertEqual(healthy.healthChecks, [.timer, .timer])

        // Pass 3 (t=102): recoverable hits its own rate limit (2/window), healthy is still checked.
        h.now = 102
        sup.runPass(.timer)
        XCTAssertEqual(recoverable.reinstalls.count, 2)
        XCTAssertEqual(healthy.healthChecks, [.timer, .timer, .timer])
    }

    func testPostPassNotificationAndReentrancyGuard() {
        let h = Harness()
        let sup = h.makeSupervisor()
        let recorder = NotificationRecorder()

        let token = NotificationCenter.default.addObserver(
            forName: HookSupervisor.passNotification,
            object: sup,
            queue: nil
        ) { note in
            let trigger = note.userInfo?["trigger"] as? String
            runOnMain {
                if let trigger { recorder.triggers.append(trigger) }
            }
        }
        defer { NotificationCenter.default.removeObserver(token) }

        let hook = FakeHook(name: "reentrant")
        hook.health = .unhealthy(reason: "need-reset")
        hook.onReinstall = { [weak sup] _, _ in
            // Re-entrant pass triggered during reinstall must be ignored.
            sup?.runPass(.screens)
        }
        sup.register(hook)

        sup.runPass(.wake)
        XCTAssertEqual(recorder.triggers, [HookTrigger.wake.rawValue])
        XCTAssertEqual(hook.reinstalls.count, 1)

        hook.health = .healthy
        sup.runPass(.session)
        sup.runPass(.screensWake)
        XCTAssertEqual(recorder.triggers, [
            HookTrigger.wake.rawValue,
            HookTrigger.session.rawValue,
            HookTrigger.screensWake.rawValue,
        ])
    }

    /// A hook that only wants ticks while broken (a hot key whose registration failed) stops the
    /// timer on the tick whose retry fixes it, and never keeps it running once healthy.
    func testRetryOnlyHookStopsTimerAfterSuccessfulReinstall() {
        let h = Harness()
        let sup = h.makeSupervisor()
        let hook = FakeHook(name: "retry-only", wantsTimerChecks: true)
        hook.health = .unhealthy(reason: "not-registered")
        hook.onReinstall = { _, _ in hook.wantsTimerChecks = false; hook.health = .healthy }
        sup.register(hook)
        XCTAssertTrue(sup.isTimerRunning)
        h.timerFire?()
        XCTAssertEqual(hook.reinstalls.count, 1)
        XCTAssertFalse(sup.isTimerRunning)
        XCTAssertEqual(h.timerStops, 1)
        // Event passes still check it.
        sup.runPass(.wake)
        XCTAssertEqual(hook.healthChecks.last, .wake)
    }

    /// Shift-snap self-healing (0.1.11 guarantee): a pointer-style hook that wants ticks is checked
    /// on every 5 s tick and reinstalled on the first tick after it goes deaf, alongside any number
    /// of event-only hooks; hooks are visited in registration order and dead hooks are pruned.
    func testTickedHookHealsOnFirstTickAmongEventOnlyHooks() {
        let h = Harness()
        let sup = h.makeSupervisor()
        XCTAssertLessThanOrEqual(HookSupervisor.checkInterval, 5)
        var order: [String] = []
        let pointer = FakeHook(name: "pointer-monitor", wantsTimerChecks: true)
        pointer.onReinstall = { _, _ in order.append("pointer") }
        var others: [FakeHook] = (0..<5).map { FakeHook(name: "event-\($0)", wantsTimerChecks: false) }
        let late = FakeHook(name: "late", wantsTimerChecks: true)
        late.onReinstall = { _, _ in order.append("late") }
        sup.register(pointer)
        others.forEach { sup.register($0) }
        sup.register(late)
        XCTAssertEqual(h.lastTimerInterval, HookSupervisor.checkInterval)

        for _ in 0..<3 { h.timerFire?() }
        XCTAssertEqual(pointer.healthChecks, [.timer, .timer, .timer])
        XCTAssertTrue(pointer.reinstalls.isEmpty)
        XCTAssertTrue(others.allSatisfy { $0.healthChecks.isEmpty })

        pointer.health = .unhealthy(reason: "deaf-flags")
        late.health = .unhealthy(reason: "x")
        h.timerFire?()
        XCTAssertEqual(order, ["pointer", "late"])
        XCTAssertEqual(pointer.reinstalls.map(\.reason), ["deaf-flags"])

        others.removeAll() // deallocates the event-only hooks
        pointer.health = .healthy
        h.timerFire?()
        XCTAssertEqual(sup.registeredCount, 2)
        XCTAssertTrue(sup.isTimerRunning)
    }
}
