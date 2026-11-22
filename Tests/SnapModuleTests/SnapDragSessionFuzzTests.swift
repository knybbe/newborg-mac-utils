import CoreGraphics
import Foundation
import XCTest
@testable import SnapModule

@MainActor
final class SnapDragSessionFuzzTests: XCTestCase {
    private enum RecordedOp {
        case begin(now: TimeInterval, gen: Int)
        case windowResolved(now: TimeInterval, gen: Int, accepted: Bool)
        case drag(now: TimeInterval, ticketSerial: Int?, replacesLost: Bool)
        case completeRead(now: TimeInterval, ticketGen: Int, ticketSerial: Int, outcome: SnapDragSession.ReadOutcome, action: SnapDragSession.ReadAction)
        case dropLostRead(now: TimeInterval, ticketGen: Int, ticketSerial: Int)
        case cancel(now: TimeInterval)
        case healthCheck(now: TimeInterval, leftDown: Bool, reason: SnapDragSession.StuckReason?)
        case sleepJump(delta: TimeInterval, now: TimeInterval)

        private static func fmt(_ t: TimeInterval) -> String {
            String(format: "%.3f", t)
        }

        var summary: String {
            switch self {
            case .begin(let now, let gen):
                return "begin(now=\(Self.fmt(now)))->gen=\(gen)"
            case .windowResolved(let now, let gen, let accepted):
                return "windowResolved(now=\(Self.fmt(now)), gen=\(gen))->\(accepted)"
            case .drag(let now, let serial, let lost):
                if let serial {
                    return "drag(now=\(Self.fmt(now)))->ticket#\(serial)(lost=\(lost))"
                }
                return "drag(now=\(Self.fmt(now)))->nil"
            case .completeRead(let now, let gen, let serial, let outcome, let action):
                return "complete(now=\(Self.fmt(now)), g\(gen)#\(serial), \(outcome))->\(action)"
            case .dropLostRead(let now, let gen, let serial):
                return "lostRead(now=\(Self.fmt(now)), g\(gen)#\(serial))"
            case .cancel(let now):
                return "cancel(now=\(Self.fmt(now)))"
            case .healthCheck(let now, let down, let reason):
                return "healthCheck(now=\(Self.fmt(now)), down=\(down))->\(reason?.rawValue ?? "nil")"
            case .sleepJump(let delta, let now):
                return "sleep(+\(Self.fmt(delta))s->\(Self.fmt(now)))"
            }
        }
    }

    private struct OpRing {
        private var buffer: [RecordedOp] = []
        private var writeIndex = 0
        private let capacity: Int

        init(capacity: Int = 24) {
            self.capacity = capacity
            self.buffer.reserveCapacity(capacity)
        }

        mutating func push(_ op: RecordedOp) {
            if buffer.count < capacity {
                buffer.append(op)
            } else {
                buffer[writeIndex] = op
            }
            writeIndex = (writeIndex + 1) % capacity
        }

        func formatLast(_ count: Int = 20) -> String {
            guard !buffer.isEmpty else { return "<none>" }
            let ordered: [RecordedOp]
            if buffer.count < capacity {
                ordered = buffer
            } else {
                ordered = Array(buffer[writeIndex...]) + Array(buffer[..<writeIndex])
            }
            let tail = ordered.suffix(count)
            return tail.map(\.summary).joined(separator: " | ")
        }
    }

    func testFuzzSnapDragSession() {
        let seeds = 2_000
        var totalOps = 0
        var totalReads = 0
        var totalLost = 0
        var totalLate = 0
        var totalOutOfOrder = 0
        var totalStaleIgnored = 0
        var totalCancels = 0
        var totalStuckRecoveries = 0
        var totalSleeps = 0
        var totalConfirms = 0

        for seedIdx in 0..<seeds {
            let seed = UInt64(seedIdx) &+ 0x5A17_0001
            var rng = SeededRNG(seed: seed)
            var session = SnapDragSession()
            var now: TimeInterval = 100.0 + rng.nextDouble(in: 0...1_000)

            var pendingResolutions: [Int] = []
            pendingResolutions.reserveCapacity(16)
            var outstanding: [SnapDragSession.ReadTicket] = []
            outstanding.reserveCapacity(32)
            var archivedTicket: SnapDragSession.ReadTicket? = nil

            var lastGeneration = session.generation
            var maxBeginGeneration = session.generation
            var lastStartedReadAt = -TimeInterval.infinity
            var trackedLastActivity = -TimeInterval.infinity
            var confirmedByMovedForGen: Int? = nil
            var maxCompletedSerial = 0

            var ring = OpRing(capacity: 24)
            let opCount = 100 + rng.nextInt(upperBound: 201) // 100...300 ops per seed

            func fail(_ message: String) {
                XCTFail("Seed \(seed): \(message). Last ops: \(ring.formatLast(20))")
            }

            func checkPostCancelInvariants(olderTicket: SnapDragSession.ReadTicket?) -> Bool {
                if session.phase != .idle || session.isConfirmed {
                    fail("after cancel expected idle & unconfirmed, got phase=\(session.phase)")
                    return false
                }
                if session.inFlight != nil {
                    fail("after cancel expected inFlight == nil, got \(String(describing: session.inFlight))")
                    return false
                }
                if session.sessionStart != nil {
                    fail("after cancel expected sessionStart == nil")
                    return false
                }
                if session.stuckReason(now: now, leftButtonDown: false) != nil
                    || session.stuckReason(now: now, leftButtonDown: true) != nil
                {
                    fail("after cancel expected stuckReason == nil")
                    return false
                }
                if let old = olderTicket, old.generation < session.generation {
                    var probe = session
                    let action = probe.readCompleted(ticket: old, outcome: .moved)
                    if action != .ignored
                        || probe.phase != session.phase
                        || probe.generation != session.generation
                        || probe.inFlight != session.inFlight
                        || probe.sessionStart != session.sessionStart
                        || probe.isConfirmed != session.isConfirmed
                    {
                        fail("after cancel older ticket returned \(action) or mutated state")
                        return false
                    }
                }
                // A new begin after cancel must start tracking with generation > all previous.
                var nextProbe = session
                let newGen = nextProbe.begin(now: now)
                if newGen <= maxBeginGeneration || newGen <= session.generation {
                    fail("begin after cancel returned non-increasing gen \(newGen) <= \(max(maxBeginGeneration, session.generation))")
                    return false
                }
                if !nextProbe.windowResolved(gen: newGen) || nextProbe.phase != .tracking {
                    fail("windowResolved(gen: \(newGen)) after begin failed to enter tracking")
                    return false
                }
                return true
            }

            func checkGlobalInvariants() -> Bool {
                // 1. Monotonic non-decreasing generation.
                if session.generation < lastGeneration {
                    fail("generation regressed from \(lastGeneration) to \(session.generation)")
                    return false
                }
                lastGeneration = session.generation

                // 2. Confirmation only after a .moved completion for the current generation.
                if session.isConfirmed != (session.phase == .confirmed) {
                    fail("isConfirmed disagreeing with phase=\(session.phase)")
                    return false
                }
                if session.isConfirmed && confirmedByMovedForGen != session.generation {
                    fail("session confirmed for gen \(session.generation) without .moved completion (recorded \(String(describing: confirmedByMovedForGen)))")
                    return false
                }

                // 3. Never permanently stuck on an in-flight read: once readTimeout has elapsed,
                //    shouldStartRead must be able to replace it (respecting readInterval).
                if session.phase == .tracking, let active = session.inFlight {
                    if now - active.startedAt >= SnapDragSession.readTimeout
                        && now - lastStartedReadAt > SnapDragSession.readInterval
                    {
                        var probe = session
                        guard let replacement = probe.shouldStartRead(now: now),
                              replacement.replacesLostRead,
                              replacement.generation == session.generation
                        else {
                            fail("timed-out in-flight read was not replaceable at now=\(now) (startedAt=\(active.startedAt))")
                            return false
                        }
                    } else {
                        let readyAt = max(
                            now,
                            max(active.startedAt + SnapDragSession.readTimeout,
                                lastStartedReadAt + SnapDragSession.readInterval + 0.001)
                        )
                        var probe = session
                        guard let replacement = probe.shouldStartRead(now: readyAt),
                              replacement.replacesLostRead,
                              replacement.generation == session.generation
                        else {
                            fail("in-flight read could not be replaced after readTimeout at readyAt=\(readyAt)")
                            return false
                        }
                    }
                }

                // 4. Stuck detection invariants.
                if session.phase == .idle {
                    if session.stuckReason(now: now, leftButtonDown: false) != nil
                        || session.stuckReason(now: now, leftButtonDown: true) != nil
                    {
                        fail("idle session reported stuckReason != nil")
                        return false
                    }
                } else {
                    if let start = session.sessionStart, now - start > SnapDragSession.maxSessionAge {
                        if session.stuckReason(now: now, leftButtonDown: true) != .timeout
                            || session.stuckReason(now: now, leftButtonDown: false) != .timeout
                        {
                            fail("session older than maxSessionAge did not report .timeout")
                            return false
                        }
                    }
                    if now - trackedLastActivity > SnapDragSession.buttonUpGrace {
                        if session.stuckReason(now: now, leftButtonDown: false) == nil {
                            fail("non-idle session with button up past buttonUpGrace reported stuckReason == nil")
                            return false
                        }
                    }
                    // Also check future stuck thresholds non-destructively.
                    if let start = session.sessionStart {
                        let pastMaxAge = start + SnapDragSession.maxSessionAge + 0.01
                        if session.stuckReason(now: pastMaxAge, leftButtonDown: true) != .timeout {
                            fail("non-idle session past maxSessionAge failed to report .timeout")
                            return false
                        }
                    }
                    let pastGrace = trackedLastActivity + SnapDragSession.buttonUpGrace + 0.01
                    if session.stuckReason(now: pastGrace, leftButtonDown: false) == nil {
                        fail("non-idle session past buttonUpGrace with button up failed to report stuckReason")
                        return false
                    }
                }

                return true
            }

            for _ in 0..<opCount {
                totalOps += 1

                // Advance monotonic clock: mostly 1-50 ms, occasionally 5-600 s (sleep/wake).
                if rng.nextInt(upperBound: 100) < 4 {
                    let jump = rng.nextDouble(in: 5.0...600.0)
                    now += jump
                    totalSleeps += 1
                    ring.push(.sleepJump(delta: jump, now: now))
                } else {
                    now += rng.nextDouble(in: 0.001...0.050)
                }

                let roll = rng.nextInt(upperBound: 100)
                if roll < 14 {
                    // Mouse-down: begin(now:)
                    let gen = session.begin(now: now)
                    trackedLastActivity = now
                    confirmedByMovedForGen = nil
                    ring.push(.begin(now: now, gen: gen))

                    if gen <= maxBeginGeneration {
                        fail("begin(now:) returned non-monotonic generation \(gen) <= \(maxBeginGeneration)")
                        return
                    }
                    maxBeginGeneration = gen
                    if session.phase != .pressed || session.inFlight != nil || session.sessionStart != now {
                        fail("begin(now:) left unexpected state phase=\(session.phase)")
                        return
                    }
                    // Probe that windowResolved succeeds for this fresh generation while not cancelled.
                    var resolveProbe = session
                    if !resolveProbe.windowResolved(gen: gen) || resolveProbe.phase != .tracking {
                        fail("windowResolved(gen: \(gen)) failed immediately after begin")
                        return
                    }
                    // 85% of presses eventually resolve a snappable window; 15% never do.
                    if rng.nextInt(upperBound: 100) < 85 {
                        pendingResolutions.append(gen)
                        if pendingResolutions.count > 16 { pendingResolutions.removeFirst() }
                    }
                } else if roll < 30 {
                    // Window resolution callback (on-time, late, or for an old generation).
                    let gen: Int
                    if !pendingResolutions.isEmpty && rng.nextInt(upperBound: 100) < 80 {
                        let idx = rng.nextInt(upperBound: pendingResolutions.count)
                        gen = pendingResolutions.remove(at: idx)
                    } else {
                        let back = rng.nextInt(upperBound: 4)
                        gen = max(0, session.generation - back)
                    }
                    let expectedAccept = (session.phase == .pressed && gen == session.generation)
                    let accepted = session.windowResolved(gen: gen)
                    ring.push(.windowResolved(now: now, gen: gen, accepted: accepted))
                    if accepted != expectedAccept {
                        fail("windowResolved(gen: \(gen)) returned \(accepted), expected \(expectedAccept)")
                        return
                    }
                } else if roll < 52 || (roll < 74 && outstanding.isEmpty) {
                    // Drag event: noteActivity + shouldStartRead.
                    session.noteActivity(now: now)
                    trackedLastActivity = now
                    let ticket = session.shouldStartRead(now: now)
                    ring.push(.drag(now: now, ticketSerial: ticket?.serial, replacesLost: ticket?.replacesLostRead ?? false))
                    if let ticket {
                        totalReads += 1
                        lastStartedReadAt = now
                        archivedTicket = ticket
                        outstanding.append(ticket)
                        if outstanding.count > 24 {
                            let dropped = outstanding.removeFirst()
                            totalLost += 1
                            ring.push(.dropLostRead(now: now, ticketGen: dropped.generation, ticketSerial: dropped.serial))
                        }
                    }
                } else if roll < 74 {
                    // Outstanding read either gets lost forever or completes (in-order / out-of-order / late / stale).
                    if rng.nextInt(upperBound: 100) < 12 {
                        let idx = rng.nextInt(upperBound: outstanding.count)
                        let dropped = outstanding.remove(at: idx)
                        totalLost += 1
                        ring.push(.dropLostRead(now: now, ticketGen: dropped.generation, ticketSerial: dropped.serial))
                    } else {
                        let idx = rng.nextInt(upperBound: 100) < 65 ? 0 : rng.nextInt(upperBound: outstanding.count)
                        let ticket = outstanding.remove(at: idx)
                        let outcomeRoll = rng.nextInt(upperBound: 100)
                        let outcome: SnapDragSession.ReadOutcome
                        if outcomeRoll < 45 {
                            outcome = .unchanged
                        } else if outcomeRoll < 72 {
                            outcome = .moved
                        } else if outcomeRoll < 86 {
                            outcome = .resized
                        } else {
                            outcome = .failed
                        }

                        let wasLate = (now - ticket.startedAt >= SnapDragSession.readTimeout)
                            || (session.inFlight != nil && session.inFlight != ticket && ticket.generation == session.generation)
                        let wasOutOfOrder = (idx > 0) || (ticket.serial < maxCompletedSerial)

                        let beforePhase = session.phase
                        let beforeGen = session.generation
                        let beforeInFlight = session.inFlight
                        let beforeStart = session.sessionStart

                        let action = session.readCompleted(ticket: ticket, outcome: outcome)
                        ring.push(.completeRead(now: now, ticketGen: ticket.generation, ticketSerial: ticket.serial, outcome: outcome, action: action))

                        if ticket.serial > maxCompletedSerial { maxCompletedSerial = ticket.serial }
                        if wasLate { totalLate += 1 }
                        if wasOutOfOrder { totalOutOfOrder += 1 }

                        if ticket.generation != beforeGen || beforePhase != .tracking {
                            if action != .ignored {
                                fail("stale/non-tracking completion returned \(action), expected .ignored")
                                return
                            }
                            totalStaleIgnored += 1
                            let expectedInFlight = (beforeInFlight == ticket) ? nil : beforeInFlight
                            if session.phase != beforePhase
                                || session.generation != beforeGen
                                || session.inFlight != expectedInFlight
                                || session.sessionStart != beforeStart
                            {
                                fail("ignored completion unexpectedly mutated session state")
                                return
                            }
                        } else {
                            switch outcome {
                            case .unchanged:
                                if action != .none || session.phase != .tracking {
                                    fail(".unchanged returned \(action), phase=\(session.phase)")
                                    return
                                }
                            case .moved:
                                if action != .confirm || session.phase != .confirmed {
                                    fail(".moved returned \(action), phase=\(session.phase)")
                                    return
                                }
                                confirmedByMovedForGen = ticket.generation
                                totalConfirms += 1
                            case .resized:
                                if action != .dropWindow || session.phase != .idle || session.sessionStart != nil {
                                    fail(".resized returned \(action), phase=\(session.phase)")
                                    return
                                }
                            case .failed:
                                if action != .cancel || session.phase != .idle || session.inFlight != nil || session.generation <= beforeGen {
                                    fail(".failed returned \(action), phase=\(session.phase)")
                                    return
                                }
                                totalCancels += 1
                                confirmedByMovedForGen = nil
                                if !checkPostCancelInvariants(olderTicket: ticket) { return }
                            }
                        }
                    }
                } else if roll < 86 {
                    // Cancel on mouse-up / Escape / screen change.
                    let older = outstanding.first ?? archivedTicket
                    session.cancel()
                    totalCancels += 1
                    confirmedByMovedForGen = nil
                    ring.push(.cancel(now: now))
                    if !checkPostCancelInvariants(olderTicket: older) { return }
                } else {
                    // Controller healthCheck(): stuckReason(now:leftButtonDown:) -> if != nil { cancel() }.
                    let leftDown = rng.nextBool(probability: 0.4)
                    let reason = session.stuckReason(now: now, leftButtonDown: leftDown)
                    ring.push(.healthCheck(now: now, leftDown: leftDown, reason: reason))
                    if reason != nil {
                        let older = outstanding.first ?? archivedTicket
                        session.cancel()
                        totalStuckRecoveries += 1
                        totalCancels += 1
                        confirmedByMovedForGen = nil
                        if !checkPostCancelInvariants(olderTicket: older) { return }
                    }
                }

                if !checkGlobalInvariants() { return }
            }
        }

        print("FUZZ SnapDragSession seeds=\(seeds) ops=\(totalOps) reads=\(totalReads) lost=\(totalLost) late=\(totalLate) outOfOrder=\(totalOutOfOrder) staleIgnored=\(totalStaleIgnored) cancels=\(totalCancels) stuckRecoveries=\(totalStuckRecoveries) sleeps=\(totalSleeps) confirms=\(totalConfirms)")

        XCTAssertGreaterThan(totalReads, 0)
        XCTAssertGreaterThan(totalLost, 0)
        XCTAssertGreaterThan(totalLate, 0)
        XCTAssertGreaterThan(totalOutOfOrder, 0)
        XCTAssertGreaterThan(totalStaleIgnored, 0)
        XCTAssertGreaterThan(totalCancels, 0)
        XCTAssertGreaterThan(totalStuckRecoveries, 0)
        XCTAssertGreaterThan(totalSleeps, 0)
        XCTAssertGreaterThan(totalConfirms, 0)
    }

    // MARK: - Directed regression tests

    /// Quick release while an AX read is still in flight (0.1.11 bug): next drag must still be recognised.
    func testQuickReleaseWhileReadInFlightAllowsNextDrag() {
        var s = SnapDragSession()
        let gen1 = s.begin(now: 10.0)
        XCTAssertTrue(s.windowResolved(gen: gen1))
        let ticket1 = s.shouldStartRead(now: 10.05)
        XCTAssertNotNil(ticket1)

        // Mouse-up arrives before ticket1 completes.
        s.cancel()
        XCTAssertEqual(s.phase, .idle)
        XCTAssertNil(s.inFlight)
        XCTAssertNil(s.stuckReason(now: 10.06, leftButtonDown: false))

        // Immediately begin a second drag while ticket1 is still outstanding.
        let gen2 = s.begin(now: 10.10)
        XCTAssertGreaterThan(gen2, gen1)
        XCTAssertTrue(s.windowResolved(gen: gen2))

        // Old ticket1 finally completes: must be ignored and not touch the new drag.
        XCTAssertEqual(s.readCompleted(ticket: ticket1!, outcome: .moved), .ignored)
        XCTAssertEqual(s.phase, .tracking)
        XCTAssertFalse(s.isConfirmed)

        // New drag starts a read and confirms cleanly.
        let ticket2 = s.shouldStartRead(now: 10.15)
        XCTAssertNotNil(ticket2)
        XCTAssertFalse(ticket2!.replacesLostRead)
        XCTAssertEqual(s.readCompleted(ticket: ticket2!, outcome: .moved), .confirm)
        XCTAssertTrue(s.isConfirmed)
    }

    /// A read lost forever is replaced once `readTimeout` elapses, and the new read can confirm the drag.
    func testReadLostForeverIsReplacedAfterTimeout() {
        var s = SnapDragSession()
        let gen = s.begin(now: 50.0)
        XCTAssertTrue(s.windowResolved(gen: gen))

        let lostTicket = s.shouldStartRead(now: 50.1)
        XCTAssertNotNil(lostTicket)
        XCTAssertFalse(lostTicket!.replacesLostRead)

        // Still blocked before timeout.
        XCTAssertNil(s.shouldStartRead(now: 50.1 + SnapDragSession.readTimeout - 0.001))

        // At timeout, a replacement ticket is issued even though lostTicket never completes.
        let replacement = s.shouldStartRead(now: 50.1 + SnapDragSession.readTimeout)
        XCTAssertNotNil(replacement)
        XCTAssertTrue(replacement!.replacesLostRead)
        XCTAssertEqual(replacement!.generation, gen)
        XCTAssertEqual(s.inFlight, replacement)

        XCTAssertEqual(s.readCompleted(ticket: replacement!, outcome: .moved), .confirm)
        XCTAssertTrue(s.isConfirmed)
    }

    /// Completion for an old generation arriving after a new drag started is ignored and leaves the new drag unaffected.
    func testOldGenerationCompletionAfterNewDragStartedIsIgnored() {
        var s = SnapDragSession()
        let gen1 = s.begin(now: 100.0)
        XCTAssertTrue(s.windowResolved(gen: gen1))
        let oldTicket = s.shouldStartRead(now: 100.1)!

        // Start a brand-new drag (calls cancel internally, bumping generation).
        let gen2 = s.begin(now: 100.2)
        XCTAssertGreaterThan(gen2, gen1)
        XCTAssertTrue(s.windowResolved(gen: gen2))
        let newTicket = s.shouldStartRead(now: 100.3)!

        // Stale completion with every dangerous outcome (.failed / .resized / .moved) must be ignored.
        for outcome: SnapDragSession.ReadOutcome in [.failed, .resized, .moved, .unchanged] {
            XCTAssertEqual(s.readCompleted(ticket: oldTicket, outcome: outcome), .ignored)
            XCTAssertEqual(s.generation, gen2)
            XCTAssertEqual(s.phase, .tracking)
            XCTAssertEqual(s.inFlight, newTicket)
            XCTAssertFalse(s.isConfirmed)
        }

        // Current drag still completes normally.
        XCTAssertEqual(s.readCompleted(ticket: newTicket, outcome: .moved), .confirm)
        XCTAssertTrue(s.isConfirmed)
        XCTAssertNil(s.inFlight)
    }
}
