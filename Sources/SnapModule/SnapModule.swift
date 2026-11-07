import AppKit
import Combine
import NewborgCore
import SwiftUI

/// Snap: hold the modifier (Shift by default) while dragging a window to drop it into zones.
/// Layouts are exact pixel rectangles per display model and mode.
public final class SnapModule: ObservableObject, AppModule {
    public let id = "snap"
    public let title = "Snap"
    public let symbol = "rectangle.split.3x1"
    public let summary = "Hold ⇧ while dragging a window to drop it into pixel-exact zones. Drag between zones to fill both."

    @Published public private(set) var isRunning = false
    @Published public private(set) var displays: [DisplayInfo] = []
    public let store: LayoutStore
    private let settings: SettingsStore
    private lazy var drag = SnapDragController(store: store, settings: settings)
    private lazy var editor = LayoutEditorController(store: store)
    private var tokens: [NSObjectProtocol] = []
    private var subs: Set<AnyCancellable> = []

    public init(settings: SettingsStore = .shared, store: LayoutStore = LayoutStore()) {
        self.settings = settings
        self.store = store
        store.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &subs)
        refreshDisplays()
    }

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        drag.start()
        let nc = NotificationCenter.default
        tokens.append(nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.drag.cancel()
            self?.refreshDisplays()
        })
        let ws = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            tokens.append(ws.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in
                self?.drag.cancel()
                if self?.editor.isOpen == true { self?.editor.close() }
            })
        }
        refreshDisplays()
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        drag.stop()
        editor.close()
        tokens.forEach {
            NotificationCenter.default.removeObserver($0)
            NSWorkspace.shared.notificationCenter.removeObserver($0)
        }
        tokens.removeAll()
    }

    public func refreshDisplays() { displays = DisplayInventory.all() }

    // MARK: Actions

    public func displayUnderPointer() -> DisplayInfo? { DisplayInventory.display(containing: PointerMonitor.globalTopLeft()) }

    public func editLayout(on display: DisplayInfo?) {
        guard let d = display ?? displayUnderPointer() else { return }
        editor.open(on: d)
    }

    public func activeLayout(for d: DisplayInfo) -> ZoneLayout? { store.activeLayout(for: d) }

    public func layoutStatus(for d: DisplayInfo) -> String {
        guard let l = store.activeLayout(for: d) else { return "No layout yet" }
        if !l.fits(in: d.geometry.usablePixelRect) { return "“\(l.name)” needs adjusting — the menu bar or Dock changed" }
        return "“\(l.name)” · \(l.zones.count) zone\(l.zones.count == 1 ? "" : "s")"
    }

    /// Other connected screens this display's layout can be copied to (same size and scaling only).
    public func copyTargets(from d: DisplayInfo) -> [DisplayInfo] {
        guard let l = store.activeLayout(for: d) else { return [] }
        let keys = store.library.copyTargets(for: l, among: displays.map(\.key))
        return displays.filter { keys.contains($0.key) }
    }

    public func incompatibleReasons(from d: DisplayInfo) -> [(DisplayInfo, String)] {
        displays.compactMap { o in
            guard o.key != d.key, let why = d.key.copyIncompatibilityReason(to: o.key) else { return nil }
            return (o, why)
        }
    }

    /// Screens that share this display's key already use the same layout.
    public func sharesLayout(_ d: DisplayInfo) -> [DisplayInfo] {
        displays.filter { $0.displayId != d.displayId && $0.key == d.key }
    }

    @discardableResult
    public func copyLayout(from d: DisplayInfo, to target: DisplayInfo) -> String? {
        guard let l = store.activeLayout(for: d) else { return "This screen has no layout yet." }
        do {
            try store.update { lib in
                let c = try lib.copy(l.id, to: target.key, usableRect: target.geometry.usablePixelRect)
                try lib.assign(c.id, to: target.key)
            }
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? "Couldn’t copy the layout."
        }
    }

    /// Offscreen design-review rendering of the editor and drag preview (no windows, no events).
    public static func previewViews(for d: DisplayInfo) -> (editor: NSView, overlay: NSView) {
        var l = LayoutTemplate.threeColumns.makeLayout(name: "Three columns", key: d.key, usable: d.geometry.usablePixelRect)
        l = (try? LayoutEditor(minSize: 64).split(l.zones[2].id, vertically: false, in: l)) ?? l
        let model = EditorModel(display: d, saved: l)
        model.selection = [l.zones[0].id, l.zones[1].id]
        let canvas = EditorCanvasView(model: model)
        let size = d.geometry.logicalFrame.size
        canvas.frame = NSRect(origin: .zero, size: size)
        let toolbar = NSHostingView(rootView: EditorToolbar(model: model, onCancel: {}, onSave: {}))
        toolbar.frame.size = toolbar.fittingSize
        toolbar.frame.origin = CGPoint(x: (size.width - toolbar.frame.width) / 2, y: 40)
        canvas.addSubview(toolbar)
        let overlay = ZonePreviewView(frame: NSRect(origin: .zero, size: size))
        overlay.display = d
        overlay.zones = l.zones
        var sel = ZoneSelector(band: d.geometry.pixels(forPoints: 12), hysteresis: 6)
        let boundary = CGPoint(x: d.geometry.globalRect(for: l.zones[0].rect).maxX - 2, y: d.geometry.logicalFrame.midY)
        overlay.selection = sel.select(at: d.geometry.pixelPoint(for: boundary), in: l.zones)
        return (canvas, overlay)
    }

    public func exportAll() { store.exportLayouts(store.library.document.layouts.map(\.id)) }
    public func importLayouts() { store.importLayouts() }
}
