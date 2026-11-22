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
        print("Rendered previews to \(dir.path)")
        exit(0)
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
