import Foundation
import XCTest
@testable import NewborgCore

@MainActor
final class HookRecoveryPolicyTests: XCTestCase {
    func testTimerRateLimitPerWindow() {
        var policy = HookRecoveryPolicy(maxReinstalls: 3, window: 60, baseBackoff: 5, maxBackoff: 300)
        for i in 0..<3 {
            let t = 100.0 + Double(i) * 10.0
            XCTAssertEqual(policy.decide(hook: 1, trigger: .timer, now: t), .allow)
            policy.recordReinstall(hook: 1, success: true, now: t)
        }
        // Budget exhausted at t = 159.9 (oldest was at 100.0).
        XCTAssertEqual(policy.decide(hook: 1, trigger: .timer, now: 159.9), .rateLimited)
        // Rate limit also caps system triggers to prevent reinstall storms.
        for trigger in HookTrigger.allCases where trigger.isSystemEvent {
            XCTAssertEqual(policy.decide(hook: 1, trigger: trigger, now: 159.9), .rateLimited)
        }
        // Once oldest attempt ages out (now - 100.0 >= 60.0), reinstall is allowed again.
        XCTAssertEqual(policy.decide(hook: 1, trigger: .timer, now: 160.0), .allow)
    }

    func testExponentialBackoffAfterConsecutiveFailuresAndCap() {
        var policy = HookRecoveryPolicy(maxReinstalls: 20, window: 1_000, baseBackoff: 5, maxBackoff: 80)

        XCTAssertEqual(policy.backoff(afterFailures: 0), 0)
        XCTAssertEqual(policy.backoff(afterFailures: -3), 0)
        XCTAssertEqual(policy.backoff(afterFailures: 1), 5)
        XCTAssertEqual(policy.backoff(afterFailures: 2), 10)
        XCTAssertEqual(policy.backoff(afterFailures: 3), 20)
        XCTAssertEqual(policy.backoff(afterFailures: 4), 40)
        XCTAssertEqual(policy.backoff(afterFailures: 5), 80)
        XCTAssertEqual(policy.backoff(afterFailures: 6), 80)
        XCTAssertEqual(policy.backoff(afterFailures: 1_000), 80)

        var now = 100.0
        let expectedDelays: [TimeInterval] = [5, 10, 20, 40, 80, 80]
        for delay in expectedDelays {
            XCTAssertEqual(policy.decide(hook: 1, trigger: .timer, now: now), .allow)
            policy.recordReinstall(hook: 1, success: false, now: now)
            let until = now + delay
            XCTAssertEqual(policy.decide(hook: 1, trigger: .timer, now: until - 0.01), .backingOff(until: until))
            now = until
        }
    }

    func testSystemTriggersBypassBackoffOncePerPeriod() {
        for systemTrigger in HookTrigger.allCases where systemTrigger.isSystemEvent {
            var policy = HookRecoveryPolicy(maxReinstalls: 10, window: 60, baseBackoff: 10, maxBackoff: 300)
            XCTAssertEqual(policy.decide(hook: 1, trigger: .timer, now: 100), .allow)
            policy.recordReinstall(hook: 1, success: false, now: 100) // backoff until 110

            // Timer trigger cannot bypass.
            XCTAssertEqual(policy.decide(hook: 1, trigger: .timer, now: 101), .backingOff(until: 110))
            // First system trigger during this backoff period bypasses it.
            XCTAssertEqual(policy.decide(hook: 1, trigger: systemTrigger, now: 102), .allow)
            // If no new backoff period was recorded, a second system trigger cannot bypass again.
            XCTAssertEqual(policy.decide(hook: 1, trigger: systemTrigger, now: 103), .backingOff(until: 110))

            // Recording a failed reinstall starts a new backoff period with one fresh bypass.
            policy.recordReinstall(hook: 1, success: false, now: 102) // consecutiveFailures = 2, backoff = 20 -> until 122
            XCTAssertEqual(policy.decide(hook: 1, trigger: .timer, now: 105), .backingOff(until: 122))
            XCTAssertEqual(policy.decide(hook: 1, trigger: systemTrigger, now: 105), .allow)
            XCTAssertEqual(policy.decide(hook: 1, trigger: .wake, now: 106), .backingOff(until: 122))
        }
    }

    func testSuccessAndHealthyResetBackoffButPreserveRateLimit() {
        var policy = HookRecoveryPolicy(maxReinstalls: 3, window: 60, baseBackoff: 10, maxBackoff: 300)

        // Two consecutive failures -> backoff 20s (until 130).
        XCTAssertEqual(policy.decide(hook: 1, trigger: .timer, now: 100), .allow)
        policy.recordReinstall(hook: 1, success: false, now: 100)
        XCTAssertEqual(policy.decide(hook: 1, trigger: .timer, now: 110), .allow)
        policy.recordReinstall(hook: 1, success: false, now: 110)
        XCTAssertEqual(policy.states[1]?.consecutiveFailures, 2)

        // Bypass via wake and succeed -> clears failure count and backoff.
        XCTAssertEqual(policy.decide(hook: 1, trigger: .wake, now: 115), .allow)
        policy.recordReinstall(hook: 1, success: true, now: 115)
        XCTAssertEqual(policy.states[1]?.consecutiveFailures, 0)
        XCTAssertEqual(policy.states[1]?.backoffUntil, -.infinity)

        // Rate-limit history was preserved (3 attempts in window -> rateLimited).
        XCTAssertEqual(policy.decide(hook: 1, trigger: .timer, now: 116), .rateLimited)

        // After window expires, healthy check also clears backoff on another failure.
        XCTAssertEqual(policy.decide(hook: 1, trigger: .timer, now: 200), .allow)
        policy.recordReinstall(hook: 1, success: false, now: 200)
        XCTAssertEqual(policy.decide(hook: 1, trigger: .timer, now: 201), .backingOff(until: 210))
        policy.recordHealthy(hook: 1)
        XCTAssertEqual(policy.states[1]?.consecutiveFailures, 0)
        XCTAssertEqual(policy.decide(hook: 1, trigger: .timer, now: 202), .allow)
    }

    func testBackwardsClockAndNonFiniteTimesDoNotTrap() {
        var policy = HookRecoveryPolicy(maxReinstalls: 2, window: 60, baseBackoff: 10, maxBackoff: 300)
        XCTAssertEqual(policy.decide(hook: 1, trigger: .timer, now: 100), .allow)
        policy.recordReinstall(hook: 1, success: false, now: 100) // backoff until 110
        let snapshot = policy.states

        // Non-finite clocks return .invalidClock and never mutate state.
        for badTime: TimeInterval in [.nan, .infinity, -.infinity] {
            XCTAssertEqual(policy.decide(hook: 1, trigger: .timer, now: badTime), .invalidClock)
            XCTAssertEqual(policy.decide(hook: 1, trigger: .wake, now: badTime), .invalidClock)
            policy.recordReinstall(hook: 1, success: true, now: badTime)
            XCTAssertEqual(policy.states, snapshot)
        }

        // Clock jumps backwards to 50: still backing off (50 < 110), and attempt at 100 is retained (50 - 100 < 60).
        XCTAssertEqual(policy.decide(hook: 1, trigger: .timer, now: 50), .backingOff(until: 110))
        XCTAssertEqual(policy.states[1]?.attempts, [100])
        // Wake bypasses backoff at t = 50 and succeeds -> 2 attempts retained (100 and 50).
        XCTAssertEqual(policy.decide(hook: 1, trigger: .wake, now: 50), .allow)
        policy.recordReinstall(hook: 1, success: true, now: 50)
        XCTAssertEqual(policy.decide(hook: 1, trigger: .timer, now: 51), .rateLimited)
    }

    func testInitSanitizationAndHookIsolation() {
        let sanitized = HookRecoveryPolicy(maxReinstalls: 0, window: -5, baseBackoff: .nan, maxBackoff: 1)
        XCTAssertEqual(sanitized.maxReinstalls, 1)
        XCTAssertEqual(sanitized.window, 60)
        XCTAssertEqual(sanitized.baseBackoff, 5)
        XCTAssertEqual(sanitized.maxBackoff, 300)

        var policy = HookRecoveryPolicy(maxReinstalls: 1, window: 60, baseBackoff: 10, maxBackoff: 300)
        XCTAssertEqual(policy.decide(hook: 1, trigger: .timer, now: 10), .allow)
        policy.recordReinstall(hook: 1, success: false, now: 10)
        XCTAssertEqual(policy.decide(hook: 1, trigger: .timer, now: 11), .rateLimited)
        // Hook 2 is unaffected.
        XCTAssertEqual(policy.decide(hook: 2, trigger: .timer, now: 11), .allow)
        // Forgetting hook 1 clears its state.
        policy.forget(hook: 1)
        XCTAssertNil(policy.states[1])
        XCTAssertEqual(policy.decide(hook: 1, trigger: .timer, now: 11), .allow)
    }

    func testFuzzPolicyInvariants() {
        let seeds = 500
        let triggers = HookTrigger.allCases
        var totalOps = 0
        var allowed = 0
        var rateLimited = 0
        var backingOff = 0
        var bypasses = 0
        var invalidClock = 0

        for seedIdx in 0..<seeds {
            let seed = UInt64(seedIdx) &+ 0xB00C_1234
            var rng = SeededRNG(seed: seed)

            let maxReinstalls = 1 + rng.nextInt(upperBound: 12)
            let window = rng.nextDouble(in: 10.0...120.0)
            let baseBackoff = rng.nextDouble(in: 1.0...15.0)
            let maxBackoff = baseBackoff + rng.nextDouble(in: 10.0...300.0)
            var policy = HookRecoveryPolicy(
                maxReinstalls: maxReinstalls,
                window: window,
                baseBackoff: baseBackoff,
                maxBackoff: maxBackoff
            )

            // Monotonic phase: strictly checks sliding-window rate limit, backoff & bypasses.
            var now = 100.0
            var history: [Int: [TimeInterval]] = [1: [], 2: [], 3: []]

            for step in 0..<180 {
                totalOps += 1
                if rng.nextInt(upperBound: 100) < 8 {
                    now += rng.nextDouble(in: 10.0...200.0)
                } else {
                    now += rng.nextDouble(in: 0.05...4.0)
                }

                let hook = 1 + rng.nextInt(upperBound: 3)
                let actionRoll = rng.nextInt(upperBound: 100)

                if actionRoll < 10 {
                    policy.recordHealthy(hook: hook)
                    if let s = policy.states[hook] {
                        if s.consecutiveFailures != 0 || s.backoffUntil != -.infinity || !s.bypassAvailable {
                            XCTFail("Seed \(seed) step \(step): recordHealthy did not reset backoff state")
                            return
                        }
                    }
                    continue
                }

                let trigger = triggers[rng.nextInt(upperBound: triggers.count)]
                let preState = policy.states[hook]
                let decision = policy.decide(hook: hook, trigger: trigger, now: now)

                let recentAttempts = (history[hook] ?? []).filter { now - $0 < window }.count

                switch decision {
                case .allow:
                    allowed += 1
                    if recentAttempts >= maxReinstalls {
                        XCTFail("Seed \(seed) step \(step): allowed despite \(recentAttempts) >= \(maxReinstalls) in window")
                        return
                    }
                    if let pre = preState, now < pre.backoffUntil {
                        if !trigger.isSystemEvent || !pre.bypassAvailable {
                            XCTFail("Seed \(seed) step \(step): allowed during backoff without eligible system bypass (trigger=\(trigger))")
                            return
                        }
                        bypasses += 1
                        if policy.states[hook]?.bypassAvailable != false {
                            XCTFail("Seed \(seed) step \(step): system bypass was not consumed")
                            return
                        }
                    }
                    let success = rng.nextBool(probability: 0.35)
                    policy.recordReinstall(hook: hook, success: success, now: now)
                    history[hook, default: []].append(now)

                    let newRecent = history[hook]!.filter { now - $0 < window }.count
                    if newRecent > maxReinstalls {
                        XCTFail("Seed \(seed) step \(step): window count \(newRecent) exceeded maxReinstalls \(maxReinstalls)")
                        return
                    }
                    if let post = policy.states[hook] {
                        if success {
                            if post.consecutiveFailures != 0 || post.backoffUntil != -.infinity {
                                XCTFail("Seed \(seed) step \(step): success did not reset backoff")
                                return
                            }
                        } else {
                            let expectedBackoff = policy.backoff(afterFailures: post.consecutiveFailures)
                            if expectedBackoff > maxBackoff || post.backoffUntil != now + expectedBackoff {
                                XCTFail("Seed \(seed) step \(step): failure backoff mismatch")
                                return
                            }
                        }
                    }
                case .rateLimited:
                    rateLimited += 1
                    if recentAttempts < maxReinstalls {
                        XCTFail("Seed \(seed) step \(step): rateLimited with only \(recentAttempts) < \(maxReinstalls) in window")
                        return
                    }
                case .backingOff(let until):
                    backingOff += 1
                    if !(now < until) {
                        XCTFail("Seed \(seed) step \(step): backingOff(until: \(until)) at now=\(now)")
                        return
                    }
                    if let pre = preState, trigger.isSystemEvent && pre.bypassAvailable {
                        XCTFail("Seed \(seed) step \(step): system trigger \(trigger) did not bypass available backoff")
                        return
                    }
                case .invalidClock:
                    XCTFail("Seed \(seed) step \(step): unexpected .invalidClock for finite now=\(now)")
                    return
                }
            }

            // Adversarial clock phase: backwards jumps, NaN, +/-infinity must never trap or corrupt state.
            for _ in 0..<20 {
                totalOps += 1
                let hook = 1 + rng.nextInt(upperBound: 3)
                let trigger = triggers[rng.nextInt(upperBound: triggers.count)]
                let clockRoll = rng.nextInt(upperBound: 5)
                let weirdNow: TimeInterval
                switch clockRoll {
                case 0: weirdNow = .nan
                case 1: weirdNow = .infinity
                case 2: weirdNow = -.infinity
                default: weirdNow = now - rng.nextDouble(in: 1.0...500.0)
                }

                let before = policy.states
                let decision = policy.decide(hook: hook, trigger: trigger, now: weirdNow)
                if !weirdNow.isFinite {
                    invalidClock += 1
                    if decision != .invalidClock || policy.states != before {
                        XCTFail("Seed \(seed): non-finite now=\(weirdNow) returned \(decision) or mutated state")
                        return
                    }
                    policy.recordReinstall(hook: hook, success: rng.nextBool(), now: weirdNow)
                    if policy.states != before {
                        XCTFail("Seed \(seed): recordReinstall with non-finite now mutated state")
                        return
                    }
                } else if decision == .allow {
                    allowed += 1
                    policy.recordReinstall(hook: hook, success: rng.nextBool(), now: weirdNow)
                } else if decision == .rateLimited {
                    rateLimited += 1
                } else if case .backingOff = decision {
                    backingOff += 1
                }
            }
        }

        print("FUZZ HookRecoveryPolicy seeds=\(seeds) ops=\(totalOps) allowed=\(allowed) rateLimited=\(rateLimited) backingOff=\(backingOff) bypasses=\(bypasses) invalidClock=\(invalidClock)")

        XCTAssertGreaterThan(allowed, 0)
        XCTAssertGreaterThan(rateLimited, 0)
        XCTAssertGreaterThan(backingOff, 0)
        XCTAssertGreaterThan(bypasses, 0)
        XCTAssertGreaterThan(invalidClock, 0)
    }
}
