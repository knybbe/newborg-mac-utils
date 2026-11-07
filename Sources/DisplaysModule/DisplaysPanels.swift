import AppKit
import NewborgCore
import SwiftUI

/// Large letters on each external screen during enrollment.
final class IdentifyOverlay {
    private var panels: [NSPanel] = []
    private var work: DispatchWorkItem?

    func label(for e: Endpoint, in list: [Endpoint]) -> String {
        let sorted = list.sorted { ($0.bounds.minX, $0.bounds.minY) < ($1.bounds.minX, $1.bounds.minY) }
        guard let i = sorted.firstIndex(where: { $0.displayId == e.displayId }) else { return "?" }
        return String(UnicodeScalar(UInt8(65 + min(i, 25))))
    }

    func show(on endpoints: [Endpoint]) {
        hide()
        for e in endpoints {
            let size = CGSize(width: 320, height: 240)
            let r = CGRect(x: e.bounds.midX - size.width / 2, y: e.bounds.midY - size.height / 2, width: size.width, height: size.height)
            let p = NSPanel(contentRect: DisplayInventory.appKit(r), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false; p.backgroundColor = .clear; p.level = .statusBar; p.ignoresMouseEvents = true
            p.isReleasedWhenClosed = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let letter = label(for: e, in: endpoints)
            p.contentView = NSHostingView(rootView:
                VStack(spacing: 6) {
                    Text(letter).font(.system(size: 120, weight: .bold, design: .rounded))
                    Text(e.name).font(.title3.weight(.medium)).foregroundStyle(.secondary)
                }
                .frame(width: size.width, height: size.height)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous)))
            p.orderFrontRegardless()
            panels.append(p)
        }
        let w = DispatchWorkItem { [weak self] in self?.hide() }
        work = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: w)
    }

    func hide() {
        work?.cancel()
        panels.forEach { $0.orderOut(nil) }
        panels.removeAll()
    }
}

/// "Keep this arrangement?" with a visible 15-second countdown on the built-in/main screen.
final class ConfirmPanelController {
    private var panel: NSPanel?

    func show(arrangement: Arrangement, deadline: Date, onKeep: @escaping () -> Void, onRevert: @escaping () -> Void) {
        close()
        let screen = NSScreen.screens.first { DisplayInventory.displayId(of: $0).map { CGDisplayIsBuiltin($0) != 0 } ?? false } ?? NSScreen.main
        guard let screen else { return }
        let size = NSSize(width: 360, height: 150)
        let origin = NSPoint(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.maxY - size.height - 40)
        let p = NSPanel(contentRect: NSRect(origin: origin, size: size), styleMask: [.titled, .nonactivatingPanel, .fullSizeContentView],
                        backing: .buffered, defer: false)
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.level = .statusBar
        p.isReleasedWhenClosed = false
        p.isMovableByWindowBackground = true
        p.contentView = NSHostingView(rootView: ConfirmView(arrangement: arrangement, deadline: deadline, onKeep: onKeep, onRevert: onRevert))
        p.orderFrontRegardless()
        p.makeKey()
        panel = p
    }

    func close() {
        panel?.orderOut(nil)
        panel = nil
    }
}

private struct ConfirmView: View {
    let arrangement: Arrangement
    let deadline: Date
    let onKeep: () -> Void
    let onRevert: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: arrangement.symbol).font(.system(size: 26)).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading) {
                    Text("Keep \(arrangement.title)?").font(.headline)
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text("Going back in \(max(0, Int(deadline.timeIntervalSince(ctx.date).rounded(.up)))) s")
                            .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                Spacer()
            }
            HStack {
                Button("Go Back", action: onRevert).keyboardShortcut(.cancelAction)
                Spacer()
                Button("Keep Arrangement", action: onKeep).keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }
        .padding(18)
        .frame(width: 360)
    }
}
