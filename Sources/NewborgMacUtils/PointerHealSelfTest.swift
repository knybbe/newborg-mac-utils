import AppKit
import NewborgCore

/// `--selftest-pointer-heal` (branch selftest-pointer-heal only, never shipped): starts ONLY the
/// pointer monitor and the hook supervisor (no modules, no settings writes), proves modifier events
/// arrive, silently drops the idle monitors, then measures how long the supervisor takes to notice
/// (a missed Shift press) and reinstall them, and checks events arrive again. Posts three lone
/// Shift taps (press + release). Prints SELFTEST lines and exits (0 = pass).
@MainActor
enum PointerHealSelfTest {
    static var flags = 0
    static var t0: TimeInterval = 0
    static var deafAt: TimeInterval = 0
    static func now() -> TimeInterval { ProcessInfo.processInfo.systemUptime }

    static func runIfRequested() {
        guard CommandLine.arguments.contains("--selftest-pointer-heal") else { return }
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        print("SELFTEST trusted=\(AXIsProcessTrusted())")
        _ = PointerMonitor.shared.subscribe { e in if e.kind == .flags { PointerHealSelfTest.flags += 1 } }
        t0 = now()
        asyncOnMain(after: 1.5) { PointerHealSelfTest.tapShift() }
        asyncOnMain(after: 2.5) { PointerHealSelfTest.silence() }
        asyncOnMain(after: 3.5) { PointerHealSelfTest.postWhileDeaf() }
        asyncOnMain(after: 3.7) { PointerHealSelfTest.poll() }
        app.run()
        exit(2)
    }

    static func silence() {
        print("SELFTEST baseline_flags_seen=\(flags) (expect 2)")
        PointerMonitor.shared._selfTestSilenceIdleMonitors()
        flags = 0
    }

    static func postWhileDeaf() {
        tapShift()
        deafAt = now()
        print("SELFTEST shift posted while deaf at t=\(String(format: "%.2f", deafAt - t0)) s")
    }

    static func poll() {
        if PointerMonitor.shared._selfTestIdleMonitorsInstalled {
            print("SELFTEST healed_after_s=\(String(format: "%.2f", now() - deafAt)) (t=\(String(format: "%.2f", now() - t0))) flags_while_deaf=\(flags)")
            flags = 0
            asyncOnMain(after: 1.0) { PointerHealSelfTest.tapShift() }
            asyncOnMain(after: 2.0) { PointerHealSelfTest.finish() }
            return
        }
        if now() - t0 > 25 {
            print("SELFTEST RESULT=FAIL not healed within \(String(format: "%.1f", now() - deafAt)) s")
            exit(1)
        }
        asyncOnMain(after: 0.05) { PointerHealSelfTest.poll() }
    }

    static func finish() {
        print("SELFTEST flags_after_heal=\(flags) (expect 2) RESULT=\(flags >= 2 ? "PASS" : "FAIL")")
        exit(flags >= 2 ? 0 : 1)
    }

    /// One lone Shift press + release (flagsChanged), posted at the HID level.
    static func tapShift() {
        let src = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: src, virtualKey: 56, keyDown: down) else { continue }
            e.type = .flagsChanged
            e.flags = down ? .maskShift : []
            e.post(tap: .cghidEventTap)
        }
    }
}
