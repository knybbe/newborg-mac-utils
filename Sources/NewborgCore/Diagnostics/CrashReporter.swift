import Foundation
import NewborgCrashC
import os

/// Minimal, safe crash recording.
///
/// * Uncaught Objective-C exceptions (those AppKit does not catch itself, e.g. on background
///   threads): name, reason and call stack are written synchronously as an `exception` report,
///   then the previous handler runs and the process terminates as before.
/// * Fatal signals: handled in C (`NewborgCrashC`), which appends one line to
///   `last-signal.log` with async-signal-safe calls only and re-raises, so ReportCrash and
///   the system crash report (harvested by `CrashReportHarvester`) is still written.
public enum CrashReporter {
    /// Plain path (no FileManager / DiagnosticsLog setup on the launch path).
    static var logDirectoryPath: String { NSHomeDirectory() + "/Library/Logs/NewborgMacUtils" }
    public static var signalLogURL: URL {
        URL(fileURLWithPath: logDirectoryPath + "/last-signal.log")
    }

    /// Installs both handlers. Cheap (one mkdir, one open, a few sigaction calls); called right
    /// after launch is ready. Idempotent.
    @MainActor
    public static func install() {
        guard nmu_crash_is_installed() == 0 else { return }
        _ = mkdir(logDirectoryPath, 0o755) // EEXIST is fine; ~/Library/Logs always exists
        if nmu_crash_install(signalLogURL.path) != 0 {
            Logger(subsystem: "fi.iki.kny.NewborgMacUtils", category: "diagnostics")
                .error("Crash signal log could not be opened; signals are still re-raised")
        }
        previousExceptionHandler = NSGetUncaughtExceptionHandler()
        NSSetUncaughtExceptionHandler(newborgUncaughtExceptionHandler)
    }
}

/// Written once on the main thread in `CrashReporter.install()` before the handler is set, then
/// only read from the exception handler; nothing else touches it.
nonisolated(unsafe) private var previousExceptionHandler: (@convention(c) (NSException) -> Void)?

private func newborgUncaughtExceptionHandler(_ exception: NSException) {
    var info = DiagnosticsLog.baseInfo(kind: "exception")
    info["name"] = exception.name.rawValue
    info["reason"] = exception.reason ?? ""
    info["callStackSymbols"] = exception.callStackSymbols
    info["thread"] = Thread.isMainThread ? "main" : "background"
    DiagnosticsLog.shared.writeSynchronously(kind: "exception", object: info)
    previousExceptionHandler?(exception)
}
