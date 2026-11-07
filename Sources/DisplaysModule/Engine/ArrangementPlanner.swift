import CoreGraphics
import Foundation

/// A complete, validated set of changes for one display transaction.
public struct DisplayPlan: Equatable, Sendable {
    public var arrangement: Arrangement
    public var origins: [CGDirectDisplayID: CGPoint] = [:]
    /// display -> master it should mirror, or nil to stop mirroring.
    public var mirrors: [CGDirectDisplayID: CGDirectDisplayID?] = [:]
    /// Endpoints that must be unplugged or switched off by hand (no public disable API).
    public var awaitingDisconnect: [CGDirectDisplayID] = []

    public init(arrangement: Arrangement) { self.arrangement = arrangement }
}

public enum PlanError: Error, Equatable, LocalizedError {
    case noBuiltin
    case needsBothScreens
    case ambiguous

    public var errorDescription: String? {
        switch self {
        case .noBuiltin: return "Open the MacBook lid — this arrangement is placed relative to the built-in screen."
        case .needsBothScreens: return "Tent needs both Duo screens connected."
        case .ambiguous: return "Newborg can’t tell the Duo screens apart. Identify them again in Settings."
        }
    }
}

/// Pure planner: computes global logical origins (top-left coordinates) for each arrangement.
/// The MacBook's built-in display keeps its origin and is never mirrored.
public enum ArrangementPlanner {
    public static func plan(_ arrangement: Arrangement, builtin: Endpoint?, connection: DuoConnection,
                            topStripOffset: Int = 0) throws -> DisplayPlan {
        guard let b = builtin?.bounds else { throw PlanError.noBuiltin }
        var upper: Endpoint?, lower: Endpoint?
        switch connection {
        case .both(let u, let l): upper = u; lower = l
        case .upperOnly(let u): upper = u
        case .lowerOnly(let l): lower = l
        case .ambiguous: throw PlanError.ambiguous
        case .notEnrolled, .absent: throw PlanError.needsBothScreens
        }
        var p = DisplayPlan(arrangement: arrangement)
        for e in [upper, lower].compactMap({ $0 }) where arrangement != .tent { p.mirrors[e.displayId] = .some(nil) }

        func size(_ e: Endpoint) -> CGSize { e.bounds.size }

        switch arrangement {
        case .left, .right:
            // Lower screen bottom-aligned with the MacBook; upper screen directly above it.
            var stackBottom = b.maxY
            for e in [lower, upper].compactMap({ $0 }) {
                let s = size(e)
                let x = arrangement == .left ? b.minX - s.width : b.maxX
                let y = stackBottom - s.height
                p.origins[e.displayId] = CGPoint(x: x, y: y)
                stackBottom = y
            }
        case .tent:
            guard let u = upper, let l = lower else { throw PlanError.needsBothScreens }
            p.origins[u.displayId] = CGPoint(x: b.maxX, y: b.minY)
            p.mirrors[l.displayId] = .some(u.displayId)
            p.mirrors[u.displayId] = .some(nil)
        case .topStrip:
            if let u = upper {
                let s = size(u)
                let x = (b.minX + (b.width - s.width) / 2).rounded(.down) + CGFloat(topStripOffset)
                p.origins[u.displayId] = CGPoint(x: x, y: b.minY - s.height)
            }
            if let l = lower {
                // Keep it reachable beside the MacBook until it is unplugged or switched off.
                p.origins[l.displayId] = CGPoint(x: b.maxX, y: b.minY)
                p.awaitingDisconnect.append(l.displayId)
            }
        }
        return p
    }
}
