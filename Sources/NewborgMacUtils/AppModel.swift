import AppKit
import Combine
import DisplaysModule
import NewborgCore
import ScreenshotModule
import SnapModule
import SwiftUI
import WindowMenuModule

/// Composition root: owns the modules and starts/stops them from settings.
@MainActor
final class AppModel: ObservableObject {
    let settings = SettingsStore.shared
    let permissions = Permissions.shared
    let screenshot: ScreenshotModule
    let windowMenu: WindowMenuModule
    let snap: SnapModule
    let displays: DisplaysModule
    var modules: [AppModule] { [screenshot, windowMenu, snap, displays] }
    /// Created on first use (General tab, or launch when auto-apply is on) — nothing at launch otherwise.
    lazy var caps2ctrl = Caps2CtrlController(settings: settings)
    private var subs: Set<AnyCancellable> = []

    /// `autoStart: false` is the offscreen preview renderer: modules are not started and Snap
    /// writes no display-name catalog.
    init(autoStart: Bool = true) {
        screenshot = ScreenshotModule(settings: settings)
        windowMenu = WindowMenuModule(settings: settings)
        // Offscreen previews (autoStart: false) never write the display-name catalog.
        snap = SnapModule(settings: settings, recordDisplayNames: autoStart)
        displays = DisplaysModule()
        if autoStart {
            settings.$settings.map(\.enabledModules).removeDuplicates().sink { [weak self] _ in
                guard let self else { return }
                asyncOnMain { self.applyEnablement() }
            }.store(in: &subs)
        }
        for m in [screenshot.objectWillChange, windowMenu.objectWillChange, snap.objectWillChange, displays.objectWillChange] {
            m.sink { [weak self] in self?.objectWillChange.send() }.store(in: &subs)
        }
    }

    func applyEnablement() {
        for m in modules {
            if settings.settings.isEnabled(m.id) { m.start() } else { m.stop() }
        }
    }

    func setEnabled(_ id: String, _ on: Bool) {
        settings.settings.enabledModules[id] = on
    }

    func binding(for id: String) -> Binding<Bool> {
        Binding(get: { self.settings.settings.isEnabled(id) }, set: { self.setEnabled(id, $0) })
    }

    func stopAll() { modules.forEach { $0.stop() } }
}
