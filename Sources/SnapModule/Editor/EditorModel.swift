import AppKit
import Combine
import NewborgCore

/// State of one full-screen editing session: the draft layout, selection and undo history.
@MainActor
final class EditorModel: ObservableObject {
    @Published private(set) var layout: ZoneLayout
    @Published var selection: [String] = []
    @Published var message: String?
    @Published var name: String
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

    let display: DisplayInfo
    let saved: ZoneLayout?
    let engine: LayoutEditor
    private var undoStack: [ZoneLayout] = []
    private var redoStack: [ZoneLayout] = []
    /// Edge last dragged or clicked, for keyboard nudging.
    var activeEdge: (zone: String, edge: ZoneEdge)?

    init(display: DisplayInfo, saved: ZoneLayout?) {
        self.display = display
        self.saved = saved
        engine = LayoutEditor(minSize: max(display.geometry.pixels(forPoints: 32), 1))
        let usable = display.geometry.usablePixelRect
        var start = saved ?? LayoutTemplate.twoColumns.makeLayout(name: "My Layout", key: display.key, usable: usable)
        if saved != nil, start.fits(in: usable) { start.usableRect = usable }
        layout = start
        name = start.name
        if saved != nil, !start.fits(in: usable) {
            message = "The menu bar or Dock has changed size; some zones now overlap it. Adjust them before saving."
        }
    }

    var isDirty: Bool { layout != saved || name != (saved?.name ?? "") }
    var singleSelected: Zone? { selection.count == 1 ? layout.zone(selection[0]) : nil }

    /// Applies an engine operation as one undoable step; on failure shows the reason and changes nothing.
    @discardableResult
    func perform(_ op: (ZoneLayout) throws -> ZoneLayout, recordUndo: Bool = true) -> Bool {
        do {
            let next = try op(layout)
            guard next != layout else { return true }
            if recordUndo { pushUndo() }
            layout = next
            selection = selection.filter { next.zone($0) != nil }
            message = nil
            return true
        } catch let e as LayoutEditError {
            message = e.message
        } catch {
            message = error.localizedDescription
        }
        return false
    }

    /// Live edge drag: replaces the layout without separate undo entries (one entry per drag).
    func beginContinuousEdit() { pushUndo() }

    func setLive(_ next: ZoneLayout) {
        layout = next
        message = nil
    }

    private func pushUndo() {
        undoStack.append(layout)
        if undoStack.count > 200 { undoStack.removeFirst() }
        redoStack.removeAll()
        refreshFlags()
    }

    func undo() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(layout)
        layout = prev
        selection = selection.filter { prev.zone($0) != nil }
        refreshFlags()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(layout)
        layout = next
        refreshFlags()
    }

    private func refreshFlags() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    // MARK: Commands

    func apply(template t: LayoutTemplate) {
        perform { cur in
            var l = t.makeLayout(name: cur.name, key: cur.displayKey, usable: display.geometry.usablePixelRect)
            l.id = cur.id
            return l
        }
        selection = []
    }

    func split(vertically: Bool) {
        guard let z = singleSelected else { message = "Select one zone to split."; return }
        perform { try engine.split(z.id, vertically: vertically, in: $0) }
    }

    func merge() {
        perform { try engine.merge(selection, in: $0) }
        if let first = selection.min() { selection = [first] }
    }

    func equalize(_ axis: Axis) {
        perform { try engine.equalize(selection, axis: axis, in: $0) }
    }

    func deleteSelection() {
        guard !selection.isEmpty else { return }
        if layout.zones.count - selection.count < 1 { message = "A layout needs at least one zone."; return }
        perform { engine.delete(selection, in: $0) }
        selection = []
    }

    func setRect(_ r: PixelRect) {
        guard let z = singleSelected else { return }
        perform { try engine.setRect(r, for: z.id, in: $0) }
    }

    func nudge(by d: Int) {
        guard let (zone, edge) = activeEdge, let z = layout.zone(zone) else { return }
        perform { try engine.moveEdge(edge, of: zone, to: edge.value(of: z.rect) + d, in: $0) }
    }

    func finalLayout() throws -> ZoneLayout {
        var l = layout
        l.name = name.trimmingCharacters(in: .whitespaces)
        try l.validate(minZoneSize: engine.minSize)
        return l
    }
}
