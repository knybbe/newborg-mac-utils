import AppKit
import NewborgCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    let model = AppModel()
    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private var outsideClickMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let b = statusItem.button {
            b.image = NSImage(systemSymbolName: "rectangle.3.group", accessibilityDescription: "Newborg Mac Utils")
            b.image?.isTemplate = true
            b.target = self
            b.action = #selector(togglePopover(_:))
            b.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.contentViewController = NSHostingController(rootView: MenuBarView(
            model: model,
            openSettings: { [weak self] tab in self?.showSettings(tab: tab) },
            quit: { NSApp.terminate(nil) }))
        if #available(macOS 13.0, *) { (popover.contentViewController as? NSHostingController<MenuBarView>)?.sizingOptions = [.preferredContentSize] }
        model.applyEnablement()
        if let i = CommandLine.arguments.firstIndex(of: "--dump-windows") {
            let path = CommandLine.arguments.indices.contains(i + 1)
                ? CommandLine.arguments[i + 1]
                : (NSHomeDirectory() + "/Library/Logs/newborg-window-dump.txt")
            _ = WindowDiagnostics.write(to: path)
        }
        if let path = ProcessInfo.processInfo.environment["NEWBORG_DUMP_WINDOWS"], !path.isEmpty {
            _ = WindowDiagnostics.write(to: path)
        }
        startDiagnosticsAfterLaunch()
        startCaps2CtrlAfterLaunch()
        if CommandLine.arguments.contains("--show-settings") {
            showSettingsGeometryProbeAndExit()
            return
        }
        if !model.settings.settings.onboardingCompleted { showOnboarding() }
        PerfProbe.startIfRequested()
        PerfProbe.simulateHangIfRequested()
    }

    /// Diagnostics stay off the launch path: crash handlers, the hang watchdog and the system
    /// crash-report import start after the app is ready (rotation runs after each report write).
    private func startDiagnosticsAfterLaunch() {
        asyncOnMain(after: 0.5) {
            CrashReporter.install()
            HangWatchdog.shared.start()
            CrashReportHarvester.harvestSoon()
        }
    }

    /// Caps2Ctrl auto-apply: nothing at all (no object, no notification port, no timer) unless
    /// the user turned it on in Settings; then a background apply + keyboard-attach watch after ready.
    private func startCaps2CtrlAfterLaunch() {
        guard model.settings.settings.caps2ctrl.autoApply else { return }
        asyncOnMain(after: 2) { [weak self] in self?.model.caps2ctrl.startAutoApply() }
    }

    func applicationWillTerminate(_ notification: Notification) { model.stopAll() }

    @objc private func togglePopover(_ sender: NSStatusBarButton) {
        if popover.isShown { popover.performClose(sender); return }
        model.permissions.refresh()
        model.snap.refreshDisplays()
        model.displays.refresh()
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func showSettings(tab: SettingsTab = .general) {
        popover.performClose(nil)
        let screen = NSScreen.main?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: SettingsWindowSizing.defaultContentWidth,
                      height: SettingsWindowSizing.defaultContentHeight)
        if settingsWindow == nil {
            let size = SettingsWindowSizing.defaultContentSize
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "Newborg Mac Utils"
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.minSize = SettingsWindowSizing.minimumContentSize
            w.center()
            settingsWindow = w
        }
        // NavigationSplitView’s intrinsic size is ~300×110. Default NSHostingController
        // sizingOptions overwrite minSize and shrink the window on every reopen — disable them.
        let host = NSHostingController(rootView: SettingsView(model: model, initialTab: tab)
            .frame(minWidth: SettingsWindowSizing.minimumContentWidth,
                   minHeight: SettingsWindowSizing.minimumContentHeight))
        // Disable ALL auto-sizing: the default (rawValue 7) overwrites minSize with
        // NavigationSplitView’s intrinsic ~300×110 and shrinks the window on reopen.
        host.sizingOptions = []
        let current = settingsWindow?.contentLayoutRect.size
        let size = SettingsWindowSizing.contentSizeForOpen(current: current.map { CGSize(width: $0.width, height: $0.height) },
                                                           visibleScreen: CGRect(origin: .zero, size: screen.size))
        settingsWindow?.contentViewController = host
        applySettingsWindowSize(size)
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
        // sizingOptions=[] asynchronously clears minSize to zero (sometimes after the first
        // layout pass) — re-assert now and once more shortly after layout settles.
        asyncOnMain { [weak self] in self?.applySettingsWindowSize(nil) }
        asyncOnMain(after: 0.15) { [weak self] in
            self?.applySettingsWindowSize(nil)
        }
    }

    /// Enforces minimum + optional content size on the Settings window after hosting changes.
    private func applySettingsWindowSize(_ content: CGSize?) {
        guard let w = settingsWindow else { return }
        let screen = NSScreen.main?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: SettingsWindowSizing.defaultContentWidth,
                      height: SettingsWindowSizing.defaultContentHeight)
        w.minSize = SettingsWindowSizing.minimumContentSize
        let proposed = content ?? w.contentLayoutRect.size
        let size = SettingsWindowSizing.contentSizeForOpen(current: proposed, visibleScreen: CGRect(origin: .zero, size: screen.size))
        if SettingsWindowSizing.isUnusable(w.contentLayoutRect.size) || content != nil {
            w.setContentSize(size)
        }
    }


    /// `NewborgMacUtils --show-settings [--settings-tab <tab>] [--appearance light|dark] [--shot <path>]`:
    /// open Settings, print geometry, simulate reopen, screenshot the window, exit.
    /// Without `--settings-tab` it opens General and reopens on Snap (as before); with it, both
    /// opens use that tab so the screenshot shows it.
    private func showSettingsGeometryProbeAndExit() {
        let args = CommandLine.arguments
        func value(after flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), args.indices.contains(i + 1) else { return nil }
            return args[i + 1]
        }
        let requestedTab = value(after: "--settings-tab").flatMap(SettingsTab.init(rawValue:))
        if value(after: "--settings-tab") != nil, requestedTab == nil {
            print("SETTINGS_PROBE unknown tab; using general")
        }
        let firstTab = requestedTab ?? .general
        let reopenTab = requestedTab ?? .snap
        let shot = value(after: "--shot") ?? "/tmp/nmu-settings-live.png"
        switch value(after: "--appearance") {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
        NSApp.setActivationPolicy(.regular)
        showSettings(tab: firstTab)
        asyncOnMain(after: 0.35) { [weak self] in
            guard let self, let w = self.settingsWindow else { print("SETTINGS_PROBE missing"); exit(2) }
            let s1 = w.frame.size
            let c1 = w.contentLayoutRect.size
            let m1 = w.minSize
            print("SETTINGS_OPEN frame=\(Int(s1.width))x\(Int(s1.height)) content=\(Int(c1.width))x\(Int(c1.height)) min=\(Int(m1.width))x\(Int(m1.height))")
            w.minSize = NSSize(width: 242, height: 112)
            w.setContentSize(NSSize(width: 298, height: 112))
            print("SETTINGS_SIMULATED_TINY frame=\(Int(w.frame.width))x\(Int(w.frame.height))")
            self.showSettings(tab: reopenTab)
            asyncOnMain(after: 0.45) {
                let s2 = w.frame.size
                let c2 = w.contentLayoutRect.size
                let m2 = w.minSize
                print("SETTINGS_REOPEN frame=\(Int(s2.width))x\(Int(s2.height)) content=\(Int(c2.width))x\(Int(c2.height)) min=\(Int(m2.width))x\(Int(m2.height))")
                let ok = s2.width >= 680 && s2.height >= 480 && m2.width >= 680 && m2.height >= 480
                print(ok ? "SETTINGS_PROBE_OK" : "SETTINGS_PROBE_FAIL")
                let task = Process()
                task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                task.arguments = ["-l", String(w.windowNumber), "-x", shot]
                try? task.run(); task.waitUntilExit()
                // Without Screen Recording, screencapture writes nothing: render the window's own
                // view hierarchy instead (no permission needed; omits the title-bar chrome).
                if !FileManager.default.fileExists(atPath: shot), let view = w.contentView?.superview ?? w.contentView,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: shot))
                    print("SETTINGS_SHOT rendered-in-process")
                }
                exit(ok ? 0 : 1)
            }
        }
    }

    func showOnboarding() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 600),
                         styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isReleasedWhenClosed = false
        w.contentViewController = NSHostingController(rootView: OnboardingView(model: model) { [weak self, weak w] in
            self?.model.settings.settings.onboardingCompleted = true
            w?.close()
        })
        w.center()
        onboardingWindow = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }
}
