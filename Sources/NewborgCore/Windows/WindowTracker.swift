import AppKit
import ApplicationServices
import Combine

/// One shared focused-window tracker for Screenshot, Window Menu and Snap. Event driven
/// (NSWorkspace activation + AXObserver notifications) with no repeating timer. Reference
/// counted: it only observes while at least one enabled module needs it.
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
        workspaceTokens.append(nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.activated(app)
        })
        workspaceTokens.append(nc.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.scheduleRefresh()
        })
        if let app = NSWorkspace.shared.frontmostApplication { activated(app) }
    }

    private func stop() {
        workspaceTokens.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        workspaceTokens.removeAll()
        detachObserver()
        focused = nil
    }

    private func activated(_ app: NSRunningApplication) {
        guard app.processIdentifier != getpid() else { return }
        // Apps grid / Dock / Spotlight / etc. must not become the focused target, and must not
        // trigger a Window Menu `orderFrontRegardless` — that dismisses the overlay.
        if SystemSurface.isIgnored(app) {
            hideFocused()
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
        let callback: AXObserverCallback = { _, _, _, refcon in
            guard let refcon else { return }
            Unmanaged<WindowTracker>.fromOpaque(refcon).takeUnretainedValue().scheduleRefresh()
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
        DispatchQueue.main.async { [weak self] in
            self?.refreshPending = false
            self?.refreshNow()
        }
    }

    public func refreshNow() {
        guard users > 0, AXIsProcessTrusted(), let app = lastApp, !app.isTerminated else {
            hideFocused()
            return
        }
        if SystemSurface.isIgnored(app) || SystemSurface.isOverlayPresentOnScreen() {
            hideFocused()
            return
        }
        let snap = AXWindow.focused(pid: app.processIdentifier).map { WindowSnapshot(window: $0, app: app) }
        if let snap, SystemSurface.shouldIgnore(snap) {
            hideFocused()
            return
        }
        if snap != focused { focused = snap }
        changes.send(snap)
    }

    private func hideFocused() {
        if focused != nil { focused = nil }
        changes.send(nil)
    }
}
