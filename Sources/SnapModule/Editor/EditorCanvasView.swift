import AppKit
import NewborgCore

/// Direct-manipulation canvas: click to select (⌘-click adds), drag shared edges, magnetic guides.
final class EditorCanvasView: NSView {
    let model: EditorModel
    private var dragging: (zone: String, edge: ZoneEdge, lastValid: Int)?
    private var guides: [(Axis, CGFloat)] = []
    private var windowEdgesX: [Int] = []
    private var windowEdgesY: [Int] = []
    private let hitSlop: CGFloat = 6

    init(model: EditorModel) {
        self.model = model
        super.init(frame: .zero)
        captureUnderlyingWindowEdges()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var geo: DisplayGeometry { model.display.geometry }

    func local(_ r: PixelRect) -> CGRect {
        geo.globalRect(for: r).offsetBy(dx: -geo.logicalFrame.minX, dy: -geo.logicalFrame.minY)
    }

    func pixel(_ p: CGPoint) -> PixelPoint {
        geo.pixelPoint(for: CGPoint(x: p.x + geo.logicalFrame.minX, y: p.y + geo.logicalFrame.minY))
    }

    /// One bounded snapshot of other apps' on-screen window edges, taken when the editor opens.
    private func captureUnderlyingWindowEdges() {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return }
        var xs = Set<Int>(), ys = Set<Int>()
        for info in list.prefix(64) {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  (info[kCGWindowOwnerPID as String] as? pid_t) != getpid(),
                  let b = info[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b), r.intersects(geo.logicalFrame), r.width > 80, r.height > 60 else { continue }
            let px = geo.pixelRect(for: r)
            xs.formUnion([px.minX, px.maxX]); ys.formUnion([px.minY, px.maxY])
        }
        windowEdgesX = Array(xs); windowEdgesY = Array(ys)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.35).setFill()
        bounds.fill()
        let usable = local(model.layout.usableRect)
        NSColor.white.withAlphaComponent(0.25).setStroke()
        let up = NSBezierPath(rect: usable.insetBy(dx: 0.5, dy: 0.5))
        up.setLineDash([6, 4], count: 2, phase: 0)
        up.stroke()

        for z in model.layout.zones {
            let selected = model.selection.contains(z.id)
            let r = local(z.rect).insetBy(dx: 3, dy: 3)
            let path = NSBezierPath(roundedRect: r, xRadius: 10, yRadius: 10)
            (selected ? NSColor.controlAccentColor.withAlphaComponent(0.35) : NSColor.white.withAlphaComponent(0.10)).setFill()
            path.fill()
            (selected ? NSColor.controlAccentColor : NSColor.white.withAlphaComponent(0.7)).setStroke()
            path.lineWidth = selected ? 3 : 1.5
            path.stroke()
            drawLabel(z, in: r)
        }
        NSColor.systemYellow.setStroke()
        for (axis, v) in guides {
            let p = NSBezierPath()
            if axis == .horizontal { p.move(to: CGPoint(x: v, y: 0)); p.line(to: CGPoint(x: v, y: bounds.height)) }
            else { p.move(to: CGPoint(x: 0, y: v)); p.line(to: CGPoint(x: bounds.width, y: v)) }
            p.lineWidth = 1
            p.setLineDash([4, 3], count: 2, phase: 0)
            p.stroke()
        }
    }

    private func drawLabel(_ z: Zone, in r: CGRect) {
        let size = "\(z.rect.width) × \(z.rect.height)"
        let big: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: min(28, max(13, r.width / 14)), weight: .semibold),
                                                   .foregroundColor: NSColor.white]
        let small: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .medium),
                                                     .foregroundColor: NSColor.white.withAlphaComponent(0.75)]
        let s1 = (size as NSString).size(withAttributes: big)
        let sub = "px · \(z.rect.x), \(z.rect.y)"
        let s2 = (sub as NSString).size(withAttributes: small)
        guard r.width > s1.width + 8, r.height > s1.height + s2.height + 8 else { return }
        (size as NSString).draw(at: CGPoint(x: r.midX - s1.width / 2, y: r.midY - s1.height / 2 - 8), withAttributes: big)
        (sub as NSString).draw(at: CGPoint(x: r.midX - s2.width / 2, y: r.midY + s1.height / 2 - 6), withAttributes: small)
    }

    // MARK: Hit testing

    private func edgeHit(at p: CGPoint) -> (String, ZoneEdge)? {
        var best: (String, ZoneEdge, CGFloat)?
        for z in model.layout.zones {
            let r = local(z.rect)
            let candidates: [(ZoneEdge, CGFloat, Bool)] = [
                (.left, abs(p.x - r.minX), p.y > r.minY && p.y < r.maxY),
                (.right, abs(p.x - r.maxX), p.y > r.minY && p.y < r.maxY),
                (.top, abs(p.y - r.minY), p.x > r.minX && p.x < r.maxX),
                (.bottom, abs(p.y - r.maxY), p.x > r.minX && p.x < r.maxX),
            ]
            for (e, d, within) in candidates where within && d <= hitSlop {
                if best == nil || d < best!.2 { best = (z.id, e, d) }
            }
        }
        return best.map { ($0.0, $0.1) }
    }

    override func resetCursorRects() {
        for z in model.layout.zones {
            let r = local(z.rect)
            addCursorRect(CGRect(x: r.minX - hitSlop, y: r.minY, width: hitSlop * 2, height: r.height), cursor: .resizeLeftRight)
            addCursorRect(CGRect(x: r.maxX - hitSlop, y: r.minY, width: hitSlop * 2, height: r.height), cursor: .resizeLeftRight)
            addCursorRect(CGRect(x: r.minX, y: r.minY - hitSlop, width: r.width, height: hitSlop * 2), cursor: .resizeUpDown)
            addCursorRect(CGRect(x: r.minX, y: r.maxY - hitSlop, width: r.width, height: hitSlop * 2), cursor: .resizeUpDown)
        }
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow, from: nil)
        if let (zone, edge) = edgeHit(at: p), let z = model.layout.zone(zone) {
            dragging = (zone, edge, edge.value(of: z.rect))
            model.activeEdge = (zone, edge)
            model.beginContinuousEdit()
            return
        }
        let px = pixel(p)
        if let z = model.layout.zones.first(where: { $0.rect.contains(px) }) {
            if event.modifierFlags.contains(.command) {
                if let i = model.selection.firstIndex(of: z.id) { model.selection.remove(at: i) } else { model.selection.append(z.id) }
            } else {
                model.selection = [z.id]
            }
        } else if !event.modifierFlags.contains(.command) {
            model.selection = []
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let d = dragging else { return }
        let p = convert(event.locationInWindow, from: nil)
        let px = pixel(p)
        var value = d.edge.axis == .horizontal ? px.x : px.y
        guides = []
        if !event.modifierFlags.contains(.option) {
            let threshold = geo.pixels(forPoints: 8, axis: d.edge.axis)
            let others = model.layout.zones.filter { $0.id != d.zone }
            let u = model.layout.usableRect
            let zoneEdges = d.edge.axis == .horizontal ? others.flatMap { [$0.rect.minX, $0.rect.maxX] } + [u.minX, u.maxX]
                                                       : others.flatMap { [$0.rect.minY, $0.rect.maxY] } + [u.minY, u.maxY]
            let windowEdges = d.edge.axis == .horizontal ? windowEdgesX : windowEdgesY
            let snapped = EdgeSnapper(threshold: threshold).snap(value, to: zoneEdges + windowEdges)
            if snapped != value {
                value = snapped
                let r = local(d.edge.axis == .horizontal ? PixelRect(x: value, y: 0, width: 0, height: 0) : PixelRect(x: 0, y: value, width: 0, height: 0))
                guides = [(d.edge.axis, d.edge.axis == .horizontal ? r.minX : r.minY)]
            }
        }
        if let next = bestValid(edge: d.edge, zone: d.zone, from: d.lastValid, toward: value) {
            model.setLive(next.layout)
            dragging?.lastValid = next.value
        }
        needsDisplay = true
    }

    /// Farthest valid edge position between the last valid value and the requested one.
    private func bestValid(edge: ZoneEdge, zone: String, from: Int, toward: Int) -> (layout: ZoneLayout, value: Int)? {
        let base = model.layout
        if let l = try? model.engine.moveEdge(edge, of: zone, to: toward, in: base) { return (l, toward) }
        var good = from, bad = toward
        while abs(bad - good) > 1 {
            let mid = (good + bad) / 2
            if (try? model.engine.moveEdge(edge, of: zone, to: mid, in: base)) != nil { good = mid } else { bad = mid }
        }
        guard good != from, let l = try? model.engine.moveEdge(edge, of: zone, to: good, in: base) else { return nil }
        return (l, good)
    }

    override func mouseUp(with event: NSEvent) {
        dragging = nil
        guides = []
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    // MARK: Keyboard

    var onCancel: (() -> Void)?
    var onSave: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        let step = event.modifierFlags.contains(.shift) ? 10 : 1
        let cmd = event.modifierFlags.contains(.command)
        switch event.keyCode {
        case 53: onCancel?()
        case 36, 76: onSave?()
        case 51, 117: model.deleteSelection()
        case 123, 126: model.nudge(by: -step)
        case 124, 125: model.nudge(by: step)
        default:
            if cmd, event.charactersIgnoringModifiers == "z" {
                event.modifierFlags.contains(.shift) ? model.redo() : model.undo()
            } else {
                super.keyDown(with: event)
            }
        }
        needsDisplay = true
    }
}
