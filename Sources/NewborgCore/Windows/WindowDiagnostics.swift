import AppKit
import ApplicationServices
import Foundation

/// Writes a comparison of 0.1.9 (legacy) vs current window picking for every regular app.
@MainActor
public enum WindowDiagnostics {
    @discardableResult
    public static func write(to path: String) -> String {
        let report = render()
        let url = URL(fileURLWithPath: path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? report.write(to: url, atomically: true, encoding: .utf8)
        return report
    }

    public static func render() -> String {
        var lines: [String] = []
        func out(_ s: String) { lines.append(s) }

        out("Newborg window-target diagnostic")
        out("AXIsProcessTrusted=\(AXIsProcessTrusted())")
        if let front = NSWorkspace.shared.frontmostApplication {
            out("NSWorkspace.frontmost=\(front.localizedName ?? "?") bid=\(front.bundleIdentifier ?? "?") pid=\(front.processIdentifier)")
        }
        let list = WindowTargetResolver.copyOnScreenWindowList()
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isTerminated }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }

        var legacyOK = 0, legacyNone = 0, newOK = 0, newNone = 0, bothSame = 0
        var rows = 0

        out("======= PER APP =======")
        for app in apps {
            let pid = app.processIdentifier
            let name = app.localizedName ?? "?"
            let cg = WindowTargetResolver.cgWindows(pid: pid, from: list)
            let front = WindowTargetLogic.frontWindow(cg)
            WindowTargetResolver.nudgeAccessibility(pid: pid)
            let focused = AXWindow.focused(pid: pid)
            let main = AXWindow.main(pid: pid)
            // Raw (unvalidated) focused/main for the legacy column.
            let rawFocused = rawAX(pid: pid, attribute: kAXFocusedWindowAttribute as String)
            let rawMain = rawAX(pid: pid, attribute: kAXMainWindowAttribute as String)
            let axWins = AXWindow.windows(pid: pid)
            let legacy = WindowTargetLogic.legacyPick(
                focused: rawFocused, main: rawMain, cgWindows: cg)
            let modern = WindowTargetLogic.pick(
                focused: focused.map(WindowTargetResolver.axFacts),
                main: main.map(WindowTargetResolver.axFacts),
                axWindows: axWins.map(WindowTargetResolver.axFacts),
                cgWindows: cg
            )

            rows += 1
            if let front, let legacy, WindowTargetLogic.framesMatch(legacy.frame, front.frame, tolerance: WindowTargetLogic.looseTolerance) {
                legacyOK += 1
            } else if legacy == nil {
                legacyNone += 1
            }
            if let front, let modern, WindowTargetLogic.framesMatch(modern.frame, front.frame, tolerance: WindowTargetLogic.looseTolerance) || modern.cgWindowID == front.id {
                newOK += 1
            } else if modern == nil {
                newNone += 1
            } else if front == nil, modern != nil {
                newOK += 1
            }
            if let l = legacy, let m = modern, l.cgWindowID == m.cgWindowID, WindowTargetLogic.framesMatch(l.frame, m.frame, tolerance: 2) {
                bothSame += 1
            }

            out("--- \(name) pid=\(pid) bid=\(app.bundleIdentifier ?? "?") hidden=\(app.isHidden)")
            out("  AX usable focused=\(focused != nil) main=\(main != nil) windows=\(axWins.count)  CG visible=\(cg.filter(\.isVisibleNormalCandidate).count)")
            out("  FRONT_CG=" + (front.map { "id=\($0.id) L\($0.layer) \(fmt($0.frame)) \($0.title.debugDescription)" } ?? "none"))
            out("  LEGACY=" + describe(legacy))
            out("  NEW=" + describe(modern))
        }

        let legacyCorrect = legacyOK
        let newCorrect = newOK
        out("======= SUMMARY =======")
        out("regular_apps=\(rows)")
        out("legacy_correct_vs_front_cg=\(legacyCorrect)/\(rows) (\(pct(legacyCorrect, rows)))  none=\(legacyNone)")
        out("new_correct_vs_front_cg=\(newCorrect)/\(rows) (\(pct(newCorrect, rows)))  none=\(newNone)")
        out("picks_identical=\(bothSame)/\(rows)")
        return lines.joined(separator: "\n") + "\n"
    }

    private static func rawAX(pid: pid_t, attribute: String) -> AXWindowFacts? {
        let app = AXWindow.application(pid)
        guard let el: AXUIElement = AXWindow.copy(app, attribute) else { return nil }
        return WindowTargetResolver.axFacts(AXWindow(element: el, pid: pid))
    }

    private static func describe(_ p: WindowTargetPick?) -> String {
        guard let p else { return "NONE" }
        return "\(p.source.rawValue) ax=\(p.usedAX) id=\(p.cgWindowID.map(String.init) ?? "-") \(fmt(p.frame)) \(p.title.debugDescription)"
    }

    private static func fmt(_ r: CGRect) -> String {
        String(format: "%.0f,%.0f %.0fx%.0f", r.minX, r.minY, r.width, r.height)
    }

    private static func pct(_ n: Int, _ d: Int) -> String {
        guard d > 0 else { return "0%" }
        return String(format: "%.0f%%", 100.0 * Double(n) / Double(d))
    }
}
