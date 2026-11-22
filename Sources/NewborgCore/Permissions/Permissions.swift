import AppKit
import ApplicationServices
import CoreGraphics

/// Accessibility and Screen Recording status. Never resets TCC except via the explicit
/// `clearStaleAccessibilityGrant()` / `clearStaleScreenRecordingGrant()` actions (bundle-id scoped).
/// The user grants in System Settings.
@MainActor
public final class Permissions: ObservableObject {
    public static let shared = Permissions()
    nonisolated public static let accessibilityBundleId = "fi.iki.kny.NewborgMacUtils"

    @Published public private(set) var accessibility = AXIsProcessTrusted()
    @Published public private(set) var screenRecording = CGPreflightScreenCaptureAccess()

    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []

    private init() {
        installObservers()
        // Event-only hook (no timer): wake / session switches re-check trust and re-add observers if lost.
        HookSupervisor.shared.register(self)
    }

    private func installObservers() {
        removeObservers()
        let ws = NSWorkspace.shared.notificationCenter
        // Re-check when any app activates (e.g. returning from System Settings). No timer.
        tokens.append((ws, ws.addMainObserver(forName: NSWorkspace.didActivateApplicationNotification) { [weak self] in
            self?.refresh()
        }))
        // Menu bar apps also get this when the popover/settings window becomes key.
        let nc = NotificationCenter.default
        tokens.append((nc, nc.addMainObserver(forName: NSApplication.didBecomeActiveNotification) { [weak self] in
            self?.refresh()
        }))
    }

    private func removeObservers() {
        for (center, o) in tokens { center.removeObserver(o) }
        tokens.removeAll()
    }

    public func refresh() {
        let ax = AXIsProcessTrusted()
        let sr = CGPreflightScreenCaptureAccess()
        if ax != accessibility {
            accessibility = ax
            WindowTracker.shared.permissionsChanged()
        }
        if sr != screenRecording { screenRecording = sr }
    }

    /// Shows the system Accessibility prompt (once per macOS policy) and opens the right Settings pane.
    public func requestAccessibility() {
        // The value of kAXTrustedCheckOptionPrompt; the imported global var is not concurrency-safe in Swift 6.
        let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        openSettings(.accessibility)
        refresh()
    }

    /// Opens Privacy → Accessibility and refreshes trust when the user comes back. Prefer this
    /// over the silent prompt when a stale grant (old ad-hoc cdhash) may already be listed.
    public func openAccessibilitySettings() {
        openSettings(.accessibility)
        refresh()
    }

    /// Clears only this app's Accessibility grant (`tccutil reset Accessibility <bundle id>`),
    /// then opens the Accessibility pane so the user can allow the current build once.
    /// Use when a leftover row from an earlier ad-hoc build blocks the new signature.
    @discardableResult
    public func clearStaleAccessibilityGrant() -> Bool {
        let ok = resetTCC(service: "Accessibility")
        openSettings(.accessibility)
        refresh()
        return ok
    }

    /// Clears only this app's Screen Recording grant (`tccutil reset ScreenCapture <bundle id>`),
    /// then opens the Screen Recording pane. Use when toggling the switch in System Settings
    /// does not restore capture after an update (stale or cdhash-adjacent TCC row).
    /// The app cannot grant the permission itself; allow it in Settings and reopen the app if needed.
    @discardableResult
    public func clearStaleScreenRecordingGrant() -> Bool {
        let ok = resetTCC(service: "ScreenCapture")
        openSettings(.screenRecording)
        refresh()
        return ok
    }

    /// Bundle-id scoped `tccutil reset` only. Never called on launch or update — only from an
    /// explicit user action. Unknown service names are rejected.
    @discardableResult
    nonisolated func resetTCC(service: String) -> Bool {
        guard Self.tccResetServices.contains(service) else { return false }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        proc.arguments = ["reset", service, Self.accessibilityBundleId]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {
            return false
        }
        return proc.terminationStatus == 0
    }

    nonisolated static let tccResetServices: Set<String> = ["Accessibility", "ScreenCapture"]

    public func requestScreenRecording() {
        if !CGRequestScreenCaptureAccess() { openSettings(.screenRecording) }
        refresh()
    }

    public enum Pane: String, Sendable {
        case accessibility = "Privacy_Accessibility"
        case screenRecording = "Privacy_ScreenCapture"
        case inputMonitoring = "Privacy_ListenEvent"
        case displays = "displays"
    }

    public func openSettings(_ pane: Pane) {
        let url: URL
        if pane == .displays {
            url = URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension")!
        } else {
            url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane.rawValue)")!
        }
        NSWorkspace.shared.open(url)
    }
}

extension Permissions: SupervisedHook {
    public var hookName: String { "permissions-observers" }
    /// Notification observers cannot silently die; only wake/session passes matter.
    public var wantsTimerChecks: Bool { false }

    public func checkHealth(_ trigger: HookTrigger) -> HookHealth {
        tokens.count == 2 ? .healthy : .unhealthy(reason: "observers-missing")
    }

    @discardableResult
    public func reinstall(_ trigger: HookTrigger, reason: String) -> Bool {
        installObservers()
        return tokens.count == 2
    }

    /// Trust can change while the Mac sleeps or another user is active; re-check once afterwards.
    /// (Screen changes do not affect permissions.)
    public func supervisorPassFinished(_ trigger: HookTrigger) {
        switch trigger {
        case .wake, .screensWake, .session: refresh()
        case .timer, .screens: break
        }
    }
}
