import AppKit
import ApplicationServices
import Combine

/// One shared focused-window tracker for Screenshot, Window Menu and Snap. Event driven
/// (NSWorkspace activation + AXObserver notifications) with no repeating timer. Reference
/// counted: it only observes while at least one enabled module needs it. While running, its
/// AXObserver is supervised by `HookSupervisor` (recreated after wake / session switches, or when
/// the observed app is gone or a newer frontmost app was missed).
@MainActor
public final class WindowTracker: ObservableObject {
    public static let shared = WindowTracker()

    /// Focused window of the most recent app that is not Newborg itself.
    @Published public private(set) var focused: WindowSnapshot?
    /// Fires on every focus/move/resize change (coalesced to one per run-loop turn).
    public let changes = PassthroughSubject<WindowSnapshot?, Never>()

    private var users = 0
    private var observer: AXObserver?
    private var observedPid: pid_t = 0
    private var workspaceTokens: [NSObjectProtocol] = []
    private var refreshPending = false
    private var hookToken: HookToken?
    private var timerPasses = 0
    public private(set) var lastApp: NSRunningApplication?

    private init() {}

    public func retain() {
        users += 1
        if users == 1 { start() }
    }

    public func release() {
        users = max(0, users - 1)
        if users == 0 { stop() }
    }

    public var isRunning: Bool { users > 0 }

    private func start() {
        let nc = NSWorkspace.shared.notificationCenter
        // Only the pid crosses from the notification block; the app is looked up again on main.
        workspaceTokens.append(nc.addMainObserver(forName: NSWorkspace.didActivateApplicationNotification, extract: { n in
            (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
        }) { [weak self] pid in
            guard let pid, let app = NSRunningApplication(processIdentifier: pid) else { return }
            self?.activated(app)
        })
        workspaceTokens.append(nc.addMainObserver(forName: NSWorkspace.activeSpaceDidChangeNotification) { [weak self] in
            self?.scheduleRefresh()
        })
        if let app = NSWorkspace.shared.frontmostApplication { activated(app) }
        hookToken = HookSupervisor.shared.register(self)
    }

    private func stop() {
        HookSupervisor.shared.unregister(hookToken)
        hookToken = nil
        workspaceTokens.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        workspaceTokens.removeAll()
        detachObserver()
        focused = nil
    }

    private func activated(_ app: NSRunningApplication) {
        guard app.processIdentifier != getpid() else { return }
        // Remember the last normal app. Control Center / Dock / our menu-bar popover must not
        // steal the Screenshot target. A locked session (loginwindow) still clears it.
        // Visible session overlays (Apps grid, Spotlight, …) hide the Window Menu strip
        // separately; they do not wipe lastApp.
        if SystemSurface.isIgnored(app) {
            if app.bundleIdentifier == "com.apple.loginwindow" { hideFocused() }
            return
        }
        lastApp = app
        attachObserver(pid: app.processIdentifier)
        scheduleRefresh()
    }

    private func attachObserver(pid: pid_t) {
        guard pid != observedPid else { return }
        detachObserver()
        guard AXIsProcessTrusted() else { return }
        var obs: AXObserver?
        // Delivered on the main run loop; `runOnMain` keeps it synchronous there.
        let callback: AXObserverCallback = { _, _, _, refcon in
            guard let refcon else { return }
            let tracker = Unmanaged<WindowTracker>.fromOpaque(refcon).takeUnretainedValue()
            runOnMain { tracker.scheduleRefresh() }
        }
        guard AXObserverCreate(pid, callback, &obs) == .success, let obs else { return }
        let app = AXWindow.application(pid)
        let me = Unmanaged.passUnretained(self).toOpaque()
        for n in [kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification, kAXWindowMovedNotification,
                  kAXWindowResizedNotification, kAXWindowMiniaturizedNotification, kAXUIElementDestroyedNotification,
                  kAXTitleChangedNotification] {
            AXObserverAddNotification(obs, app, n as CFString, me)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .commonModes)
        observer = obs
        observedPid = pid
    }

    private func detachObserver() {
        if let obs = observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .commonModes)
        }
        observer = nil
        observedPid = 0
    }

    /// Re-attach after Accessibility permission is granted.
    public func permissionsChanged() {
        observedPid = 0
        if let app = lastApp { attachObserver(pid: app.processIdentifier) }
        scheduleRefresh()
    }

    public func scheduleRefresh() {
        guard !refreshPending else { return }
        refreshPending = true
        asyncOnMain { [weak self] in
            self?.refreshPending = false
            self?.refreshNow()
        }
    }

    public func refreshNow() {
        guard users > 0, AXIsProcessTrusted(), let app = lastApp, !app.isTerminated else {
            hideFocused()
            return
        }
        if SystemSurface.isIgnored(app) {
            hideFocused()
            return
        }
        let snap = WindowTargetResolver.snapshot(app: app)
        if snap != focused { focused = snap }
        changes.send(snap)
    }

    private func hideFocused() {
        if focused != nil { focused = nil }
        changes.send(nil)
    }
}

extension WindowTracker: SupervisedHook {
    public var hookName: String { "window-tracker" }
    nonisolated static let deepCheckEvery = 6

    /// A normal app (not Newborg, not a system surface) is frontmost: the one we should observe.
    private var frontmostTarget: NSRunningApplication? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid(),
              !SystemSurface.isIgnored(app) else { return nil }
        return app
    }

    public func checkHealth(_ trigger: HookTrigger) -> HookHealth {
        guard users > 0 else { return .healthy }
        switch trigger {
        case .wake, .screensWake: return .unhealthy(reason: "wake")
        case .session: return .unhealthy(reason: "session")
        case .screens: return .healthy // modules already refresh on screen changes
        case .timer:
            // Activation notifications reattach the observer anyway; a deep check every 6th timer
            // pass (~30 s) is enough and keeps the idle cost of the 5 s supervisor timer at ~0.
            timerPasses &+= 1
            guard timerPasses % Self.deepCheckEvery == 0 else { return .healthy }
        }
        guard AXIsProcessTrusted() else { return .healthy } // nothing can be observed yet
        if let front = frontmostTarget, front.processIdentifier != observedPid { return .unhealthy(reason: "missed-activation") }
        guard let obs = observer else {
            return lastApp == nil ? .healthy : .unhealthy(reason: "observer-missing")
        }
        if let app = lastApp, app.isTerminated { return .unhealthy(reason: "app-gone") }
        if !CFRunLoopContainsSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .commonModes) {
            return .unhealthy(reason: "source-missing")
        }
        return .healthy
    }

    /// Recreates the observer for the current frontmost app (or the last one), then refreshes.
    @discardableResult
    public func reinstall(_ trigger: HookTrigger, reason: String) -> Bool {
        guard users > 0 else { return true }
        detachObserver()
        if let front = frontmostTarget {
            activated(front)
        } else if let app = lastApp, !app.isTerminated {
            attachObserver(pid: app.processIdentifier)
            scheduleRefresh()
        } else {
            lastApp = nil
            scheduleRefresh()
            return true
        }
        return observer != nil || !AXIsProcessTrusted()
    }
}
