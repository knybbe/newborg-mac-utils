import AppKit

PreviewRenderer.runIfRequested()
MainActor.assumeIsolated { PointerHealSelfTest.runIfRequested() }

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory) // menu bar only, no Dock icon
app.run()
