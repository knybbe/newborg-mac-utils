// Window Menu — original clean-room implementation for Newborg Mac Utils (MIT).
import AppKit
import Combine
import NewborgCore

/// Shows the frontmost app's menus on its focused window's title bar. ⌃⌥M toggles them.
@MainActor
public final class WindowMenuModule: ObservableObject, AppModule {
    public let id = "windowMenu"
    public let title = "Window Menu"
    public let symbol = "menubar.rectangle"
    public let summary = "Puts the app’s menus right on the window’s title bar, so they’re never a long mouse trip away."

    @Published public private(set) var isRunning = false
    @Published public private(set) var hotKeyAvailable = true

    private let strip = TitleBarStripController()
    private var hotKey: HotKey?
    private var subs: Set<AnyCancellable> = []
    private var pointerToken: UUID?
    private var sleepTokens: [NSObjectProtocol] = []
    private var hookToken: HookToken?
    private let settings: SettingsStore
    /// will-sleep, screens-sleep, session-resign, space change, screen parameters.
    private static let observerCount = 5

    public init(settings: SettingsStore = .shared) { self.settings = settings }

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        WindowTracker.shared.retain()
        WindowTracker.shared.changes.receive(on: RunLoop.main).sink { [weak self] in self?.strip.update(for: $0) }.store(in: &subs)
        settings.$settings.map(\.menuHotKey).removeDuplicates().sink { [weak self] in self?.registerHotKey($0) }.store(in: &subs)
        pointerToken = PointerMonitor.shared.subscribe { [weak self] e in
            switch e.kind {
            case .down: self?.strip.collapseIfOutside(e.location)
            case .dragged: break
            default: break
            }
        }
        installObservers()
        hookToken = HookSupervisor.shared.register(self)
        WindowTracker.shared.scheduleRefresh()
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        HookSupervisor.shared.unregister(hookToken)
        hookToken = nil
        subs.removeAll()
        hotKey?.unregister()
        hotKey = nil
        PointerMonitor.shared.unsubscribe(pointerToken)
        pointerToken = nil
        removeObservers()
        strip.tearDown()
        WindowTracker.shared.release()
    }

    private func installObservers() {
        removeObservers()
        let nc = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
                  NSWorkspace.activeSpaceDidChangeNotification] {
            sleepTokens.append(nc.addMainObserver(forName: n) { [weak self] in self?.strip.hide() })
        }
        sleepTokens.append(NotificationCenter.default.addMainObserver(forName: NSApplication.didChangeScreenParametersNotification) { [weak self] in
            self?.strip.hide()
            WindowTracker.shared.scheduleRefresh()
        })
    }

    private func removeObservers() {
        sleepTokens.forEach {
            NSWorkspace.shared.notificationCenter.removeObserver($0)
            NotificationCenter.default.removeObserver($0)
        }
        sleepTokens.removeAll()
    }

    private func registerHotKey(_ combo: HotKey.Combo) {
        hotKey?.unregister()
        let k = HotKey(combo) { [weak self] in self?.strip.toggleFromHotKey() }
        // Registration failures are retried by HookSupervisor with backoff.
        k.onRegistrationChange = { [weak self] ok in self?.hotKeyAvailable = ok }
        hotKey = k
        hotKeyAvailable = k.isRegistered
    }
}

extension WindowMenuModule: SupervisedHook {
    public var hookName: String { "window-menu-observers" }
    /// Notification observers cannot silently die; only wake/session passes matter.
    public var wantsTimerChecks: Bool { false }

    public func checkHealth(_ trigger: HookTrigger) -> HookHealth {
        guard isRunning else { return .healthy }
        return sleepTokens.count == Self.observerCount ? .healthy : .unhealthy(reason: "observers-missing")
    }

    @discardableResult
    public func reinstall(_ trigger: HookTrigger, reason: String) -> Bool {
        guard isRunning else { return true }
        installObservers()
        return sleepTokens.count == Self.observerCount
    }

    /// After wake or a session switch the focused window may have changed without an activation
    /// notification; resync the strip. (Screen-parameter changes are already observed above.)
    public func supervisorPassFinished(_ trigger: HookTrigger) {
        guard isRunning else { return }
        switch trigger {
        case .wake, .screensWake, .session: WindowTracker.shared.scheduleRefresh()
        case .timer, .screens: break
        }
    }
}
