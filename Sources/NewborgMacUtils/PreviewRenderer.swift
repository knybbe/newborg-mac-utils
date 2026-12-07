import AppKit
import NewborgCore
import SnapModule
import SwiftUI

/// `NewborgMacUtils --render-previews <dir>` draws the main UI offscreen to PNGs for design review
/// and exits. It starts no modules, requests no permissions and shows no windows.
@MainActor
enum PreviewRenderer {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--render-previews"), i + 1 < args.count else { return }
        let dir = URL(fileURLWithPath: args[i + 1])
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let model = AppModel(autoStart: false)
        // Snap grid transfer previews run on a seeded temp store: never the real layouts/catalog.
        let seeded = seededSnap()
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let suffix = appearance == .aqua ? "light" : "dark"
            for tab in PopoverTab.allCases {
                UserDefaults.standard.set(tab.rawValue, forKey: "popoverTab")
                render(MenuBarView(model: model, openSettings: { _ in }, quit: {}), size: nil, appearance: appearance,
                       to: dir.appendingPathComponent("popover-\(tab.rawValue)-\(suffix).png"))
            }
            for tab in SettingsTab.allCases {
                render(SettingsView(model: model, initialTab: tab), size: NSSize(width: 760, height: 600), appearance: appearance,
                       to: dir.appendingPathComponent("settings-\(tab.rawValue)-\(suffix).png"))
            }
            render(OnboardingView(model: model, done: {}), size: nil, appearance: appearance,
                   to: dir.appendingPathComponent("onboarding-\(suffix).png"))
            render(SettingsView(model: model, initialTab: .snap, snap: seeded.snap), size: NSSize(width: 760, height: 860),
                   appearance: appearance, to: dir.appendingPathComponent("snap-layouts-inactive-\(suffix).png"))
            if let plan = seeded.plan {
                render(PasteGridSheet(plan: plan, onApply: {}, onCancel: {}), size: nil, appearance: appearance,
                       to: dir.appendingPathComponent("snap-paste-confirm-\(suffix).png"))
            }
        }
        if let d = DisplayInventory.all().first {
            let views = SnapModule.previewViews(for: d)
            for (name, v) in [("snap-editor", views.editor), ("snap-drag-preview", views.overlay)] {
                let bg = NSImageView(frame: v.frame)
                bg.image = NSImage(size: v.frame.size, flipped: false) { r in
                    NSGradient(colors: [NSColor(srgbRed: 0.25, green: 0.35, blue: 0.5, alpha: 1), NSColor(srgbRed: 0.55, green: 0.45, blue: 0.6, alpha: 1)])!.draw(in: r, angle: 45)
                    return true
                }
                let container = NSView(frame: v.frame)
                container.addSubview(bg)
                container.addSubview(v)
                renderView(container, appearance: .darkAqua, to: dir.appendingPathComponent("\(name).png"))
            }
        }
        try? FileManager.default.removeItem(at: seeded.dir)
        print("Rendered previews to \(dir.path)")
        exit(0)
    }

    /// A SnapModule on a fresh temp directory: one connected-looking row from the real first
    /// display, one saved screen that isn't connected ("DELL U4320Q", 3840 × 2160 px) with its
    /// catalog name, and a paste plan for the confirmation sheet. Nothing touches the real state.
    static func seededSnap() -> (snap: SnapModule, plan: GridImportPlan?, dir: URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("newborg-preview-\(UUID().uuidString)", isDirectory: true)
        let store = LayoutStore(directory: dir)
        let dell = DisplayLayoutKey(vendorId: 4268, productId: 41120, pixelWidth: 3840, pixelHeight: 2160,
                                    logicalWidth: 2560, logicalHeight: 1440, rotationDegrees: 0)
        let home = LayoutTemplate.threeColumns.makeLayout(name: "Home", key: dell,
                                                          usable: PixelRect(x: 0, y: 0, width: 3840, height: 2112))
        let connected = DisplayInventory.all().first.map {
            LayoutTemplate.mainAndSide.makeLayout(name: "Desk", key: $0.key, usable: $0.geometry.usablePixelRect)
        }
        try? store.update { lib in
            lib.upsert(home)
            try lib.assign(home.id, to: dell)
            if let c = connected {
                lib.upsert(c)
                try lib.assign(c.id, to: c.displayKey)
            }
        }
        var catalog = DisplayCatalog(directory: dir)
        catalog.record([(key: dell, name: "DELL U4320Q")])
        let snap = SnapModule(settings: SettingsStore(directory: dir), store: store,
                              pasteboard: InMemoryGridPasteboard(), recordDisplayNames: false)

        let lg = DisplayLayoutKey(vendorId: 7789, productId: 30471, pixelWidth: 3840, pixelHeight: 2160,
                                  logicalWidth: 1920, logicalHeight: 1080, rotationDegrees: 0)
        let lgUsable = PixelRect(x: 0, y: 50, width: 3840, height: 2110)
        let grid = SnapGridTransfer(app: "Newborg Win Utils", appVersion: "0.1.4", platform: "Windows",
                                    displayName: "DELL U4320Q",
                                    display: SnapGridDisplay(pixelWidth: 3840, pixelHeight: 2160, logicalWidth: 2560,
                                                             logicalHeight: 1440, scalePercent: 150),
                                    layout: SnapGridLayout(home))
        let current = LayoutTemplate.twoRows.makeLayout(name: "Rows", key: lg, usable: lgUsable)
        let plan = try? GridImportPlan.make(grid: grid, targetKey: lg, targetName: "LG HDR 4K",
                                            targetUsable: lgUsable, current: current)
        return (snap, plan, dir)
    }

    static func renderView(_ v: NSView, appearance: NSAppearance.Name, to url: URL) {
        let w = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        w.appearance = NSAppearance(named: appearance)
        w.contentView = v
        v.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    static func render<V: View>(_ view: V, size: NSSize?, appearance: NSAppearance.Name, to url: URL) {
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        host.appearance = NSAppearance(named: appearance)
        let s = size ?? host.fittingSize
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: s), styleMask: [.borderless], backing: .buffered, defer: false)
        w.appearance = NSAppearance(named: appearance)
        w.contentView = host
        host.frame = NSRect(origin: .zero, size: s)
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
