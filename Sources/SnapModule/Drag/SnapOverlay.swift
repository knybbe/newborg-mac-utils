import AppKit
import NewborgCore

/// Click-through overlay showing a display's zones and the current snap target.
final class SnapOverlayWindow: NSPanel {
    let zoneView = ZonePreviewView()

    init(display: DisplayInfo) {
        super.init(contentRect: DisplayInventory.appKit(display.geometry.logicalFrame), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        zoneView.display = display
        contentView = zoneView
    }
}

final class ZonePreviewView: NSView {
    var display: DisplayInfo?
    var zones: [Zone] = [] { didSet { needsDisplay = true } }
    var selection: ZoneSelection? { didSet { if oldValue != selection { needsDisplay = true } } }
    var showDimensions = true

    override var isFlipped: Bool { true }

    func local(_ r: PixelRect) -> CGRect {
        guard let d = display else { return .zero }
        let g = d.geometry.globalRect(for: r)
        return g.offsetBy(dx: -d.geometry.logicalFrame.minX, dy: -d.geometry.logicalFrame.minY)
    }

    override func draw(_ dirtyRect: NSRect) {
        for z in zones {
            let r = local(z.rect).insetBy(dx: 4, dy: 4)
            let p = NSBezierPath(roundedRect: r, xRadius: 12, yRadius: 12)
            NSColor.black.withAlphaComponent(0.18).setFill()
            p.fill()
            NSColor.white.withAlphaComponent(0.55).setStroke()
            p.lineWidth = 1.5
            p.stroke()
        }
        guard let s = selection else { return }
        let r = local(s.rect).insetBy(dx: 4, dy: 4)
        let p = NSBezierPath(roundedRect: r, xRadius: 12, yRadius: 12)
        NSColor.controlAccentColor.withAlphaComponent(0.32).setFill()
        p.fill()
        NSColor.controlAccentColor.setStroke()
        p.lineWidth = 3
        p.stroke()
        if showDimensions {
            drawPill("\(s.rect.width) × \(s.rect.height) px", centeredIn: r)
        }
    }

    func drawPill(_ text: String, centeredIn r: CGRect) {
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor.white]
        let size = (text as NSString).size(withAttributes: attrs)
        let pill = CGRect(x: r.midX - size.width / 2 - 12, y: r.midY - size.height / 2 - 6, width: size.width + 24, height: size.height + 12)
        NSColor.black.withAlphaComponent(0.55).setFill()
        NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
        (text as NSString).draw(at: CGPoint(x: pill.minX + 12, y: pill.minY + 6), withAttributes: attrs)
    }
}

/// Brief, non-interactive message near the pointer (e.g. app kept a minimum size).
final class SnapToast {
    private var panel: NSPanel?
    private var work: DispatchWorkItem?

    func show(_ text: String, near p: CGPoint) {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .labelColor
        let size = label.fittingSize
        let frame = DisplayInventory.appKit(CGRect(x: p.x - size.width / 2 - 14, y: p.y + 24, width: size.width + 28, height: size.height + 14))
        let panel = self.panel ?? {
            let pnl = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            pnl.isOpaque = false; pnl.backgroundColor = .clear; pnl.ignoresMouseEvents = true; pnl.level = .floating
            pnl.isReleasedWhenClosed = false
            return pnl
        }()
        let fx = NSVisualEffectView(frame: NSRect(origin: .zero, size: frame.size))
        fx.material = .hudWindow; fx.state = .active; fx.wantsLayer = true; fx.layer?.cornerRadius = frame.height / 2
        label.frame = NSRect(x: 14, y: 7, width: size.width, height: size.height)
        fx.addSubview(label)
        panel.contentView = fx
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        self.panel = panel
        work?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.panel?.orderOut(nil) }
        work = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: w)
    }
}
