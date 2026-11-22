import CoreGraphics
import Foundation

/// Pure description of one AX window candidate, so matching can be unit-tested without Accessibility.
public struct AXWindowFacts: Equatable, Sendable {
    public var role: String?
    public var subrole: String?
    public var title: String
    public var frame: CGRect?
    public var isMinimized: Bool
    public var isFullScreen: Bool

    public init(role: String?, subrole: String? = nil, title: String = "", frame: CGRect?,
                isMinimized: Bool = false, isFullScreen: Bool = false) {
        self.role = role
        self.subrole = subrole
        self.title = title
        self.frame = frame
        self.isMinimized = isMinimized
        self.isFullScreen = isFullScreen
    }

    /// A real window we can resize or attach UI to — not the application element, menu bar, or desktop.
    public var isUsableWindow: Bool {
        guard role == "AXWindow", let frame, frame.width >= 50, frame.height >= 50, !isMinimized else { return false }
        return true
    }
}

/// One on-screen CG window, in the order `CGWindowListCopyWindowInfo` returns (front to back).
public struct CGWindowFacts: Equatable, Sendable {
    public var id: UInt32
    public var layer: Int
    public var alpha: Double
    public var title: String
    public var frame: CGRect
    public var zOrder: Int

    public init(id: UInt32, layer: Int, alpha: Double = 1, title: String = "", frame: CGRect, zOrder: Int) {
        self.id = id
        self.layer = layer
        self.alpha = alpha
        self.title = title
        self.frame = frame
        self.zOrder = zOrder
    }

    public var isVisibleNormalCandidate: Bool {
        alpha > 0.01 && frame.width >= 50 && frame.height >= 50
    }
}

public enum WindowTargetSource: String, Equatable, Sendable {
    case axFocused
    case axMain
    case axWindowMatchingFrontCG
    case axOnlyWindow
    case cgFront
}

public struct WindowTargetPick: Equatable, Sendable {
    public var source: WindowTargetSource
    public var title: String
    public var frame: CGRect
    public var cgWindowID: UInt32?
    public var usedAX: Bool

    public init(source: WindowTargetSource, title: String, frame: CGRect, cgWindowID: UInt32?, usedAX: Bool) {
        self.source = source
        self.title = title
        self.frame = frame
        self.cgWindowID = cgWindowID
        self.usedAX = usedAX
    }
}

/// Chooses the active window of one app from AX candidates + that app's on-screen CG windows.
public enum WindowTargetLogic {
    public static let tightTolerance: CGFloat = 2
    public static let looseTolerance: CGFloat = 24

    public static func framesMatch(_ a: CGRect, _ b: CGRect, tolerance: CGFloat) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
    }

    public static func matchingCGWindows(_ frame: CGRect, in windows: [CGWindowFacts], tolerance: CGFloat) -> [CGWindowFacts] {
        windows.filter { $0.isVisibleNormalCandidate && framesMatch($0.frame, frame, tolerance: tolerance) }
    }

    public static func uniqueMatch(_ frame: CGRect, in windows: [CGWindowFacts]) -> CGWindowFacts? {
        let tight = matchingCGWindows(frame, in: windows, tolerance: tightTolerance)
        if tight.count == 1 { return tight[0] }
        let loose = matchingCGWindows(frame, in: windows, tolerance: looseTolerance)
        if loose.count == 1 { return loose[0] }
        return nil
    }

    /// Frontmost reasonable window: prefer layer 0 (normal), then any visible window, list order is front-to-back.
    public static func frontWindow(_ windows: [CGWindowFacts]) -> CGWindowFacts? {
        let visible = windows.filter(\.isVisibleNormalCandidate).sorted { $0.zOrder < $1.zOrder }
        return visible.first(where: { $0.layer == 0 }) ?? visible.first
    }

    /// 0.1.9 behaviour: take AX focused or main as-is, even if it is the application element
    /// (no role/frame check) and drop it when a unique CG match is at a non-normal level.
    public static func legacyPick(focused: AXWindowFacts?, main: AXWindowFacts?,
                                  cgWindows: [CGWindowFacts]) -> WindowTargetPick? {
        let raw = focused ?? main
        guard let raw else { return nil }
        guard let frame = raw.frame, frame.width > 0, frame.height > 0 else { return nil }
        if let match = uniqueMatch(frame, in: cgWindows), match.layer != 0 { return nil }
        let id = uniqueMatch(frame, in: cgWindows)?.id
        return WindowTargetPick(source: focused != nil ? .axFocused : .axMain,
                                title: raw.title, frame: frame, cgWindowID: id, usedAX: true)
    }

    public static func pick(focused: AXWindowFacts?, main: AXWindowFacts?,
                            axWindows: [AXWindowFacts],
                            cgWindows: [CGWindowFacts]) -> WindowTargetPick? {
        let usableAX = axWindows.filter(\.isUsableWindow)
        let front = frontWindow(cgWindows)

        func pickAX(_ facts: AXWindowFacts, source: WindowTargetSource) -> WindowTargetPick? {
            guard facts.isUsableWindow, let frame = facts.frame else { return nil }
            let match = uniqueMatch(frame, in: cgWindows)
            let title = facts.title.isEmpty ? (match?.title ?? "") : facts.title
            return WindowTargetPick(source: source, title: title, frame: frame,
                                    cgWindowID: match?.id ?? frontIfSame(frame, front)?.id,
                                    usedAX: true)
        }

        if let focused, let p = pickAX(focused, source: .axFocused) { return p }
        if let main, let p = pickAX(main, source: .axMain) { return p }

        if let front {
            if let ax = usableAX.first(where: { facts in
                facts.frame.map { framesMatch($0, front.frame, tolerance: looseTolerance) } ?? false
            }), let frame = ax.frame {
                let title = ax.title.isEmpty ? front.title : ax.title
                return WindowTargetPick(source: .axWindowMatchingFrontCG, title: title, frame: frame,
                                        cgWindowID: front.id, usedAX: true)
            }
        }

        if usableAX.count == 1, let only = usableAX.first, let p = pickAX(only, source: .axOnlyWindow) {
            return p
        }

        if let front {
            let title = front.title
            return WindowTargetPick(source: .cgFront, title: title, frame: front.frame,
                                    cgWindowID: front.id, usedAX: false)
        }
        return nil
    }

    private static func frontIfSame(_ frame: CGRect, _ front: CGWindowFacts?) -> CGWindowFacts? {
        guard let front, framesMatch(frame, front.frame, tolerance: looseTolerance) else { return nil }
        return front
    }
}
