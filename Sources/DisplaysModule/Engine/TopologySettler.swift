import Foundation

/// Debounces display reconfiguration bursts: fires `quiet` seconds after the last event but never
/// later than `cap` seconds after the first, so plugging two cables does not apply a one-screen profile.
public struct TopologySettler: Sendable {
    public var quiet: TimeInterval
    public var cap: TimeInterval
    public private(set) var firstEvent: TimeInterval?
    public private(set) var lastEvent: TimeInterval?

    public init(quiet: TimeInterval = 0.75, cap: TimeInterval = 3.0) {
        self.quiet = quiet
        self.cap = cap
    }

    public mutating func note(eventAt t: TimeInterval) {
        if firstEvent == nil { firstEvent = t }
        lastEvent = t
    }

    public func fireTime() -> TimeInterval? {
        guard let f = firstEvent, let l = lastEvent else { return nil }
        return min(l + quiet, f + cap)
    }

    public mutating func reset() { firstEvent = nil; lastEvent = nil }
}
