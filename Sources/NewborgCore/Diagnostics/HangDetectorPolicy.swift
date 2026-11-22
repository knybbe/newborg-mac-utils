import Foundation

/// The decision logic behind `HangWatchdog`, free of threads and run loops so it can be tested.
/// Times are monotonic seconds (uptime, which stops while the Mac sleeps, so sleep is never a hang).
///
/// Input on every check: when the main run loop last woke up and has not gone back to sleep yet
/// (`busySince`, nil when it is waiting), and the last completed busy period.
public struct HangDetectorPolicy: Sendable, Equatable {
    public struct Interval: Equatable, Sendable {
        public var start: TimeInterval
        public var end: TimeInterval
        public init(start: TimeInterval, end: TimeInterval) { self.start = start; self.end = end }
        public var duration: TimeInterval { end - start }
    }

    public enum Action: Equatable, Sendable {
        /// Main has been busy longer than the threshold (reported once per busy period).
        /// `sample` asks for a main-thread stack sample (rate-limited by `sampleCooldown`).
        case hangStarted(duration: TimeInterval, sample: Bool)
        /// A hang ended (or a hang shorter than one check interval was seen only afterwards).
        case hangEnded(duration: TimeInterval)
    }

    /// Busy longer than this is a hang.
    public var threshold: TimeInterval
    /// At most one stack sample per this many seconds.
    public var sampleCooldown: TimeInterval

    /// Start of the busy period already reported as a hang.
    public private(set) var reportedStart: TimeInterval?
    /// Start of the last completed period already handled (reported or judged not a hang).
    public private(set) var handledCompletedStart: TimeInterval?
    public private(set) var lastSampleAt: TimeInterval?

    public init(threshold: TimeInterval = 2, sampleCooldown: TimeInterval = 30 * 60) {
        self.threshold = threshold.isFinite && threshold > 0 ? threshold : 2
        self.sampleCooldown = sampleCooldown.isFinite && sampleCooldown >= 0 ? sampleCooldown : 30 * 60
    }

    /// One periodic check. Returns the actions to log, in order.
    public mutating func evaluate(busySince: TimeInterval?, lastCompleted: Interval?, now: TimeInterval) -> [Action] {
        guard now.isFinite else { return [] }
        let busy = busySince.flatMap { $0.isFinite ? $0 : nil }
        var actions: [Action] = []

        // 1. A reported hang is over once main is idle or busy with a newer period.
        if let r = reportedStart, busy != r {
            let duration: TimeInterval
            if let c = lastCompleted, c.start == r, c.end.isFinite { duration = c.duration } else { duration = now - r }
            actions.append(.hangEnded(duration: max(0, duration)))
            reportedStart = nil
            handledCompletedStart = r
        }

        // 2. A hang that started and ended between two checks: report it after the fact.
        if let c = lastCompleted, c.start.isFinite, c.end.isFinite, c.start != handledCompletedStart, c.start != reportedStart {
            handledCompletedStart = c.start
            if c.duration > threshold { actions.append(.hangEnded(duration: c.duration)) }
        }

        // 3. Main busy past the threshold right now: report once per busy period.
        if let b = busy, reportedStart != b, now - b > threshold {
            let sample = lastSampleAt.map { now - $0 >= sampleCooldown || now < $0 } ?? true
            if sample { lastSampleAt = now }
            actions.append(.hangStarted(duration: now - b, sample: sample))
            reportedStart = b
        }
        return actions
    }
}

/// Pulls the main thread's call graph out of `/usr/bin/sample` output.
public enum HangSampleParser {
    public static let maxBytes = 64 * 1024

    /// The `Thread_… main-thread` section of the call graph, or nil if it cannot be found.
    public static func mainThreadSection(_ text: String) -> String? {
        let lines = text.components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { isThreadHeader($0) && ($0.contains("main-thread") || $0.contains("Thread_") && $0.contains(" main")) }) else {
            return nil
        }
        var out: [String] = [lines[start]]
        var i = start + 1
        while i < lines.count {
            let l = lines[i]
            if isThreadHeader(l) || l.trimmingCharacters(in: .whitespaces).isEmpty { break }
            out.append(l)
            i += 1
        }
        return out.joined(separator: "\n")
    }

    /// `    1234 Thread_5678   DispatchQueue_1: …` (a call-graph thread header line).
    static func isThreadHeader(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard let space = t.firstIndex(of: " ") else { return false }
        return t[..<space].allSatisfy(\.isNumber) && t[space...].trimmingCharacters(in: .whitespaces).hasPrefix("Thread_")
    }

    /// The main-thread section when found, else the whole output; truncated to `maxBytes` UTF-8.
    public static func excerpt(_ text: String) -> String {
        truncate(mainThreadSection(text) ?? text)
    }

    static func truncate(_ s: String) -> String {
        let data = Data(s.utf8)
        guard data.count > maxBytes else { return s }
        // Cut at a UTF-8 boundary.
        var end = maxBytes
        while end > 0, (data[end] & 0xC0) == 0x80 { end -= 1 }
        return (String(data: data.prefix(end), encoding: .utf8) ?? "") + "\n…[truncated]"
    }
}
