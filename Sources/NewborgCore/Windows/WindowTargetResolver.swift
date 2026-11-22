import AppKit
import ApplicationServices
import CoreGraphics
import os

/// Live AX + CG resolution of one app's active window, using `WindowTargetLogic`.
public enum WindowTargetResolver {
    /// Pids already nudged. Lock-protected: resolution may run off the main thread.
    private static let nudged = OSAllocatedUnfairLock(initialState: Set<pid_t>())

    /// Ask Chromium / Electron to expose a real AX tree. Cached per pid; failures are ignored.
    public static func nudgeAccessibility(pid: pid_t) {
        guard nudged.withLock({ $0.insert(pid).inserted }) else { return }
        let app = AXWindow.application(pid)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }

    public static func axFacts(_ w: AXWindow) -> AXWindowFacts {
        AXWindowFacts(role: w.role, subrole: w.subrole, title: w.title, frame: w.frame,
                      isMinimized: w.isMinimized, isFullScreen: w.isFullScreen)
    }

    public static func cgWindows(pid: pid_t, from list: [[String: Any]]) -> [CGWindowFacts] {
        var out: [CGWindowFacts] = []
        for (i, info) in list.enumerated() {
            guard (info[kCGWindowOwnerPID as String] as? pid_t) == pid else { continue }
            let id = info[kCGWindowNumber as String] as? UInt32 ?? 0
            let layer = info[kCGWindowLayer as String] as? Int ?? 0
            let alpha = info[kCGWindowAlpha as String] as? Double ?? 1
            let title = info[kCGWindowName as String] as? String ?? ""
            guard let b = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: b) else { continue }
            out.append(CGWindowFacts(id: id, layer: layer, alpha: alpha, title: title, frame: frame, zOrder: i))
        }
        return out
    }

    public static func copyOnScreenWindowList() -> [[String: Any]] {
        (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
    }

    public static func resolve(app: NSRunningApplication, windowList: [[String: Any]]? = nil) -> (WindowTargetPick, AXWindow?)? {
        let pid = app.processIdentifier
        let list = windowList ?? copyOnScreenWindowList()
        let cg = cgWindows(pid: pid, from: list)
        var focused = AXWindow.focused(pid: pid)
        var main = AXWindow.main(pid: pid)
        var axWins = AXWindow.windows(pid: pid)
        if axWins.filter({ axFacts($0).isUsableWindow }).isEmpty, !cg.filter(\.isVisibleNormalCandidate).isEmpty {
            nudgeAccessibility(pid: pid)
            focused = AXWindow.focused(pid: pid)
            main = AXWindow.main(pid: pid)
            axWins = AXWindow.windows(pid: pid)
        }
        let pick = WindowTargetLogic.pick(
            focused: focused.map(axFacts),
            main: main.map(axFacts),
            axWindows: axWins.map(axFacts),
            cgWindows: cg
        )
        guard let pick else { return nil }

        let ax: AXWindow?
        switch pick.source {
        case .axFocused: ax = focused
        case .axMain: ax = main
        case .axWindowMatchingFrontCG, .axOnlyWindow:
            ax = axWins.first(where: { w in
                guard let f = w.frame else { return false }
                return WindowTargetLogic.framesMatch(f, pick.frame, tolerance: WindowTargetLogic.looseTolerance)
            })
        case .cgFront:
            ax = axWins.first(where: { w in
                guard let f = w.frame else { return false }
                return WindowTargetLogic.framesMatch(f, pick.frame, tolerance: WindowTargetLogic.looseTolerance)
            }) ?? AXWindow.at(CGPoint(x: pick.frame.midX, y: pick.frame.midY + min(40, pick.frame.height / 4)))
                .flatMap { $0.pid == pid ? $0 : nil }
        }
        return (pick, ax)
    }

    public static func snapshot(app: NSRunningApplication, windowList: [[String: Any]]? = nil) -> WindowSnapshot? {
        guard let (pick, ax) = resolve(app: app, windowList: windowList) else { return nil }
        return WindowSnapshot(window: ax, app: app, cgWindowID: pick.cgWindowID,
                              titleOverride: pick.title, frameOverride: pick.frame)
    }
}
