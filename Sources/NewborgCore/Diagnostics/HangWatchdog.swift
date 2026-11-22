import Foundation
import os

/// Lightweight main-thread hang detector.
///
/// A `CFRunLoopObserver` on the main run loop records when main wakes up (`afterWaiting`) and when
/// it goes back to sleep (`beforeWaiting`): two lock-protected stores per run-loop wake-up, nothing
/// while idle. A background utility timer runs `HangDetectorPolicy` only while main stays awake: a
/// wake-up arms a one-shot check 1 s later (500 ms leeway) and going back to sleep well under the
/// threshold cancels it, so normal activity and an idle app cost no background wake-ups; the check
/// re-arms itself while main is still busy or a hang is open. A busy
/// period over 2 s is logged once (`os_log` fault + `hang` JSON report), with a main-thread stack
/// sample from `/usr/bin/sample` at most once per 30 minutes; the final duration is logged when
/// main recovers. Nothing here ever blocks or waits on the main thread.
@MainActor
public final class HangWatchdog {
    public static let shared = HangWatchdog()

    private let core = HangMonitorCore()
    private var observer: CFRunLoopObserver?
    private var timer: DispatchSourceTimer?

    public init() {}

    public var isRunning: Bool { timer != nil }

    /// Idempotent. Call once after launch.
    public func start() {
        guard timer == nil else { return }
        timer = core.makeTimer() // before the observer, which arms it
        if let o = core.makeObserver() {
            CFRunLoopAddObserver(CFRunLoopGetMain(), o, .commonModes)
            observer = o
        }
    }

    public func stop() {
        if let observer {
            CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)
            CFRunLoopObserverInvalidate(observer)
        }
        observer = nil
        timer?.cancel()
        timer = nil
    }
}

/// The thread-safe half of `HangWatchdog`: state behind an unfair lock, touched by the main-thread
/// run-loop observer and the background check timer.
final class HangMonitorCore: Sendable {
    private struct Main: Sendable {
        var busySince: TimeInterval?
        var lastCompleted: HangDetectorPolicy.Interval?
        /// A check is scheduled (or running). Set by the main thread, cleared by the check or by
        /// the main thread when a busy period ends well under the threshold.
        var armed = false
        /// A reported hang has not ended yet (set by the check).
        var hangOpen = false
    }

    nonisolated static let checkInterval: DispatchTimeInterval = .seconds(1)
    nonisolated static let checkLeeway: DispatchTimeInterval = .milliseconds(500)
    /// The one-shot check timer, set once by `makeTimer()` before the observer is installed.
    private let timerBox = OSAllocatedUnfairLock<DispatchSourceTimer?>(uncheckedState: nil)

    private let main = OSAllocatedUnfairLock(initialState: Main())
    private let policy = OSAllocatedUnfairLock(initialState: HangDetectorPolicy())
    private let queue = DispatchQueue(label: "fi.iki.kny.NewborgMacUtils.hang-watchdog", qos: .utility)
    private let log = Logger(subsystem: "fi.iki.kny.NewborgMacUtils", category: "diagnostics")
    private let reports: DiagnosticsLog

    init(reports: DiagnosticsLog = .shared) { self.reports = reports }

    static func now() -> TimeInterval {
        // Mach absolute time: monotonic, stops during sleep, one cheap call.
        TimeInterval(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
    }

    func makeObserver() -> CFRunLoopObserver? {
        let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        return CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, activities, true, 0) { [self] _, activity in
            noteMainRunLoop(activity)
        }
    }

    /// Creates the (idle, unscheduled) one-shot check timer. Call before installing the observer.
    func makeTimer() -> DispatchSourceTimer {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .distantFuture, repeating: .never, leeway: Self.checkLeeway)
        t.setEventHandler { [self] in check() }
        t.resume()
        timerBox.withLockUnchecked { $0 = t }
        return t
    }

    private func scheduleCheck() {
        timerBox.withLockUnchecked { $0 }?.schedule(deadline: .now() + Self.checkInterval, repeating: .never, leeway: Self.checkLeeway)
    }

    private func cancelCheck() {
        timerBox.withLockUnchecked { $0 }?.schedule(deadline: .distantFuture, repeating: .never, leeway: Self.checkLeeway)
    }

    /// Same default as `HangDetectorPolicy().threshold`.
    private let threshold = HangDetectorPolicy().threshold

    /// Main thread, on every run-loop wake-up and before every sleep.
    private func noteMainRunLoop(_ activity: CFRunLoopActivity) {
        let now = Self.now()
        enum Step { case none, arm, disarm }
        let step = main.withLock { m -> Step in
            if activity == .afterWaiting {
                m.busySince = now
                if m.armed { return .none }
                m.armed = true
                return .arm
            }
            let start = m.busySince
            if let start { m.lastCompleted = .init(start: start, end: now) }
            m.busySince = nil
            // The usual case: main slept again long before a hang. Cancel the pending check so an
            // idle app's occasional wake-ups (5 s supervisor tick, events) cost no background wake.
            if m.armed, !m.hangOpen, let start, now - start <= threshold {
                m.armed = false
                return .disarm
            }
            return .none
        }
        switch step {
        case .arm: scheduleCheck()
        case .disarm: cancelCheck()
        case .none: break
        }
    }

    /// Background queue, about once a second while main is awake.
    private func check() {
        let snapshot = main.withLock { $0 }
        let now = Self.now()
        let (actions, hangOpen) = policy.withLock { p in
            (p.evaluate(busySince: snapshot.busySince, lastCompleted: snapshot.lastCompleted, now: now), p.reportedStart != nil)
        }
        for a in actions { report(a) }
        // Disarm only under the lock and only if main is asleep, so a wake-up racing with this
        // check either sees `armed` cleared (and re-arms) or is still covered by the re-arm here.
        let again = main.withLock { m -> Bool in
            m.hangOpen = hangOpen
            if hangOpen || m.busySince != nil || m.lastCompleted.map({ $0.start != snapshot.lastCompleted?.start }) == true {
                return true
            }
            m.armed = false
            return false
        }
        if again { scheduleCheck() }
    }

    private func report(_ action: HangDetectorPolicy.Action) {
        switch action {
        case .hangStarted(let duration, let sample):
            let d = String(format: "%.1f", duration)
            log.fault("Main thread hang: busy for \(d, privacy: .public) s so far")
            if sample {
                // Sampling takes ~1–2 s; keep the check queue free meanwhile.
                DispatchQueue.global(qos: .utility).async { [self] in
                    let text = Self.sampleMainThread(timeout: 15) // first-run symbolication can take several seconds
                    var info = DiagnosticsLog.baseInfo(kind: "hang")
                    info["phase"] = "started"
                    info["durationSoFar"] = duration
                    info["mainThreadSample"] = text.map(HangSampleParser.excerpt) ?? "unavailable"
                    reports.write(kind: "hang", object: info)
                }
            } else {
                var info = DiagnosticsLog.baseInfo(kind: "hang")
                info["phase"] = "started"
                info["durationSoFar"] = duration
                info["mainThreadSample"] = "skipped (rate limit: one sample per 30 minutes)"
                reports.write(kind: "hang", object: info)
            }
        case .hangEnded(let duration):
            let d = String(format: "%.1f", duration)
            log.fault("Main thread hang ended after \(d, privacy: .public) s")
            var info = DiagnosticsLog.baseInfo(kind: "hang")
            info["phase"] = "ended"
            info["duration"] = duration
            reports.write(kind: "hang", object: info)
        }
    }

    /// `/usr/bin/sample <pid> 1 -mayDie -file <tmp>`, killed after `timeout` seconds. Background only.
    static func sampleMainThread(timeout: TimeInterval) -> String? {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("nmu-hang-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        p.arguments = [String(ProcessInfo.processInfo.processIdentifier), "1", "-mayDie", "-file", tmp.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        do { try p.run() } catch { return nil }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            p.terminate()
            return nil
        }
        return try? String(contentsOf: tmp, encoding: .utf8)
    }
}
