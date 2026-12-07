import AppKit
import Combine
import NewborgCore
import SwiftUI

/// A status line for Settings: plain text, error tint, and whether an Undo button belongs to it.
public struct GridMessage: Equatable, Sendable {
    public var text: String
    public var isError: Bool
    public var offersUndo: Bool

    public init(text: String, isError: Bool, offersUndo: Bool = false) {
        self.text = text
        self.isError = isError
        self.offersUndo = offersUndo
    }

    public static func info(_ text: String) -> GridMessage { GridMessage(text: text, isError: false) }
    public static func error(_ text: String) -> GridMessage { GridMessage(text: text, isError: true) }
}

/// Snap: hold the modifier (Shift by default) while dragging a window to drop it into zones.
/// Layouts are exact pixel rectangles per display model and mode.
@MainActor
public final class SnapModule: ObservableObject, AppModule {
    public let id = "snap"
    public let title = "Snap"
    public let symbol = "rectangle.split.3x1"
    public let summary = "Hold ⇧ while dragging a window to drop it into pixel-exact zones. Drag between zones to fill both."

    @Published public private(set) var isRunning = false
    @Published public private(set) var displays: [DisplayInfo] = []
    /// The one-shot undo of the last pasted/copied grid (memory only).
    @Published public private(set) var pendingUndo: GridUndo?
    public let store: LayoutStore
    /// Remembered screen names (`display-catalog.json` next to `layouts.json`).
    public private(set) var catalog: DisplayCatalog
    private let pasteboard: any GridPasteboard
    private let recordDisplayNames: Bool
    private let settings: SettingsStore
    private lazy var drag = SnapDragController(store: store, settings: settings)
    private lazy var editor = LayoutEditorController(store: store)
    private var tokens: [NSObjectProtocol] = []
    private var subs: Set<AnyCancellable> = []
    private var hookToken: HookToken?
    /// Observers `start()` installs: screen parameters, will-sleep, session-resign.
    private static let observerCount = 3

    /// - Parameters:
    ///   - catalogDirectory: where `display-catalog.json` lives; defaults to the store's directory.
    ///   - pasteboard: Copy Grid / Paste Grid clipboard; defaults to the general pasteboard.
    ///   - recordDisplayNames: false = never write the catalog (offscreen previews).
    public init(settings: SettingsStore = .shared, store: LayoutStore? = nil, catalogDirectory: URL? = nil,
                pasteboard: (any GridPasteboard)? = nil, recordDisplayNames: Bool = true) {
        let store = store ?? LayoutStore()
        self.settings = settings
        self.store = store
        self.catalog = DisplayCatalog(directory: catalogDirectory ?? store.directory)
        self.pasteboard = pasteboard ?? SystemGridPasteboard()
        self.recordDisplayNames = recordDisplayNames
        store.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &subs)
        refreshDisplays()
    }

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        drag.start()
        installObservers()
        hookToken = HookSupervisor.shared.register(self)
        refreshDisplays()
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        HookSupervisor.shared.unregister(hookToken)
        hookToken = nil
        drag.stop()
        editor.close()
        removeObservers()
    }

    private func installObservers() {
        removeObservers()
        let nc = NotificationCenter.default
        tokens.append(nc.addMainObserver(forName: NSApplication.didChangeScreenParametersNotification) { [weak self] in
            self?.drag.cancel()
            self?.refreshDisplays()
        })
        let ws = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            tokens.append(ws.addMainObserver(forName: n) { [weak self] in
                self?.drag.cancel()
                if self?.editor.isOpen == true { self?.editor.close() }
            })
        }
    }

    private func removeObservers() {
        tokens.forEach {
            NotificationCenter.default.removeObserver($0)
            NSWorkspace.shared.notificationCenter.removeObserver($0)
        }
        tokens.removeAll()
    }

    /// Re-reads the connected screens and remembers their names (the catalog file is written only
    /// when a name is new or changed).
    public func refreshDisplays() {
        let now = DisplayInventory.all()
        displays = now
        if recordDisplayNames {
            catalog.record(now.map { (key: $0.key, name: $0.name) })
        }
    }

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

    /// Other connected screens this display's layout can be copied to (same pixel size only).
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

    /// Copies `d`'s active layout to `target` (same pixel size; scaled to fit its menu bar/Dock
    /// when needed) and makes it active there. Returns an error text, or nil on success.
    /// The change can be undone once with `undoLastGridChange()`.
    @discardableResult
    public func copyLayout(from d: DisplayInfo, to target: DisplayInfo) -> String? {
        let m = copyGrid(from: d, to: target)
        return m.isError ? m.text : nil
    }

    // MARK: Grid transfer (Settings › Snap › Layouts)

    /// Saved screens that aren't connected now (spec: "Inactive").
    public var inactiveDisplays: [InactiveDisplay] {
        store.library.inactiveDisplays(connected: displays.map(\.key), catalog: catalog)
    }

    /// Connected screens an inactive screen's grid can be copied to: equal pixel size only.
    public func copyTargets(forInactive i: InactiveDisplay) -> [DisplayInfo] {
        displays.filter { $0.key.isCopyCompatible(with: i.key) }
    }

    /// A friendly line explaining why an inactive grid can't be copied anywhere, or nil.
    public func copyUnavailableReason(forInactive i: InactiveDisplay) -> String? {
        guard copyTargets(forInactive: i).isEmpty else { return nil }
        if displays.isEmpty { return "Connect a screen to copy this grid to it." }
        return "No connected screen is \(i.pixelSizeLabel). A grid can only be copied to a screen with the same pixel size — or use Copy Grid and paste it on another Mac or PC."
    }

    /// Connected → connected copy with plan + undo.
    public func copyGrid(from d: DisplayInfo, to target: DisplayInfo) -> GridMessage {
        guard let l = store.activeLayout(for: d) else { return .error("This screen has no saved grid yet.") }
        return copy(l, sourceName: d.name, to: target)
    }

    /// Inactive → connected copy with plan + undo.
    public func copyInactive(_ i: InactiveDisplay, to target: DisplayInfo) -> GridMessage {
        copy(i.layout, sourceName: i.title, to: target)
    }

    private func copy(_ l: ZoneLayout, sourceName: String, to target: DisplayInfo) -> GridMessage {
        do {
            let plan = try GridImportPlan.make(layout: l, sourceName: sourceName, targetKey: target.key, targetName: target.name,
                                               targetUsable: target.geometry.usablePixelRect,
                                               current: store.library.activeLayout(for: target.key))
            return applyGridPlan(plan, verb: "Copied")
        } catch {
            return .error(Self.describe(error, fallback: "Couldn’t copy the grid."))
        }
    }

    /// Copy Grid: the connected screen's active layout as versioned JSON on the clipboard.
    public func copyGridToClipboard(from d: DisplayInfo) -> GridMessage {
        guard let l = store.activeLayout(for: d) else { return .error("This screen has no saved grid yet.") }
        return writeToClipboard(l, displayName: d.name)
    }

    /// Copy Grid for a saved screen that isn't connected.
    public func copyGridToClipboard(inactive i: InactiveDisplay) -> GridMessage {
        writeToClipboard(i.layout, displayName: i.name)
    }

    private func writeToClipboard(_ l: ZoneLayout, displayName: String?) -> GridMessage {
        let grid = SnapGridTransfer(layout: l, displayName: displayName, appVersion: Updater.currentVersion)
        guard let text = try? grid.encodedString(), pasteboard.writeText(text) else {
            return .error("Couldn’t put the grid on the clipboard. Try again.")
        }
        return .info("Copied “\(l.name)” (\(l.displayKey.pixelWidth) × \(l.displayKey.pixelHeight) px) to the clipboard.")
    }

    /// Paste Grid, step 1: read, decode, validate and place the clipboard grid on `d` without
    /// saving anything. Throws a friendly `LocalizedError`.
    public func pasteGridPlan(onto d: DisplayInfo) throws -> GridImportPlan {
        guard let text = pasteboard.readText(),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw SnapGridError.empty }
        let grid = try SnapGridTransfer.decode(text)
        return try GridImportPlan.make(grid: grid, targetKey: d.key, targetName: d.name,
                                       targetUsable: d.geometry.usablePixelRect,
                                       current: store.library.activeLayout(for: d.key))
    }

    /// Paste Grid, step 2 (after the user confirmed): save the plan and offer Undo.
    public func applyGridPlan(_ plan: GridImportPlan) -> GridMessage {
        applyGridPlan(plan, verb: "Pasted")
    }

    private func applyGridPlan(_ plan: GridImportPlan, verb: String) -> GridMessage {
        do {
            pendingUndo = try store.applyGridPlan(plan)
        } catch {
            return .error(Self.describe(error, fallback: "Couldn’t save the grid."))
        }
        var text = "\(verb) “\(plan.layout.name)” \(verb == "Pasted" ? "on" : "to") \(plan.targetName)."
        if plan.adjusted { text += " Zones were adjusted slightly to fit the menu bar and Dock." }
        return GridMessage(text: text, isError: false, offersUndo: true)
    }

    /// One-shot Undo of the last applied grid: previous active layout (or none) comes back and the
    /// added layout is removed.
    public func undoLastGridChange() -> GridMessage {
        guard let u = pendingUndo else { return .info("Nothing to undo.") }
        let previous = u.previousLayoutId.flatMap { id in store.library.document.layouts.first { $0.id == id } }
        do {
            try store.undoGridChange(u)
        } catch {
            return .error(Self.describe(error, fallback: "Couldn’t undo."))
        }
        pendingUndo = nil
        if let previous { return .info("Undone. \(u.targetName) uses “\(previous.name)” again.") }
        return .info("Undone. \(u.targetName) has no grid again.")
    }

    private static func describe(_ error: Error, fallback: String) -> String {
        (error as? LocalizedError)?.errorDescription ?? fallback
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

extension SnapModule: SupervisedHook {
    public var hookName: String { "snap-observers" }
    /// Notification observers cannot silently die; only wake/session passes matter.
    public var wantsTimerChecks: Bool { false }

    public func checkHealth(_ trigger: HookTrigger) -> HookHealth {
        guard isRunning else { return .healthy }
        return tokens.count == Self.observerCount ? .healthy : .unhealthy(reason: "observers-missing")
    }

    @discardableResult
    public func reinstall(_ trigger: HookTrigger, reason: String) -> Bool {
        guard isRunning else { return true }
        installObservers()
        return tokens.count == Self.observerCount
    }

    /// Screens can change while asleep or switched away without a parameters notification
    /// reaching us; resync the display list then. (Screen-parameter changes are already observed.)
    public func supervisorPassFinished(_ trigger: HookTrigger) {
        guard isRunning else { return }
        switch trigger {
        case .wake, .session: refreshDisplays()
        case .timer, .screensWake, .screens: break
        }
    }
}

