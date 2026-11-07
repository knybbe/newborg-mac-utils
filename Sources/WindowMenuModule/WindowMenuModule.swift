// Window Menu — original clean-room implementation for Newborg Mac Utils (MIT).
import AppKit
import Combine
import NewborgCore

/// Shows the frontmost app's menus on its focused window's title bar. ⌃⌥M toggles them.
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
    private let settings: SettingsStore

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
        let nc = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
                  NSWorkspace.activeSpaceDidChangeNotification] {
            sleepTokens.append(nc.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.strip.hide() })
        }
        sleepTokens.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.strip.hide()
            WindowTracker.shared.scheduleRefresh()
        })
        WindowTracker.shared.scheduleRefresh()
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        subs.removeAll()
        hotKey?.unregister()
        hotKey = nil
        PointerMonitor.shared.unsubscribe(pointerToken)
        pointerToken = nil
        sleepTokens.forEach {
            NSWorkspace.shared.notificationCenter.removeObserver($0)
            NotificationCenter.default.removeObserver($0)
        }
        sleepTokens.removeAll()
        strip.tearDown()
        WindowTracker.shared.release()
    }

    private func registerHotKey(_ combo: HotKey.Combo) {
        hotKey?.unregister()
        hotKey = HotKey(combo) { [weak self] in self?.strip.toggleFromHotKey() }
        hotKeyAvailable = hotKey != nil
    }
}
