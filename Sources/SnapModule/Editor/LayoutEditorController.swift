import AppKit
import Combine
import NewborgCore
import SwiftUI

private final class EditorWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Opens the full-screen overlay editor on one display (not a new Space; other screens stay usable).
@MainActor
final class LayoutEditorController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var model: EditorModel?
    private var canvas: EditorCanvasView?
    private var subs: Set<AnyCancellable> = []
    private let store: LayoutStore
    var onClose: (() -> Void)?

    init(store: LayoutStore) { self.store = store }

    var isOpen: Bool { window != nil }

    func open(on display: DisplayInfo) {
        close()
        let model = EditorModel(display: display, saved: store.activeLayout(for: display))
        let frame = DisplayInventory.appKit(display.geometry.logicalFrame)
        let w = EditorWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.level = .statusBar
        w.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        w.isReleasedWhenClosed = false
        w.delegate = self

        let canvas = EditorCanvasView(model: model)
        canvas.onCancel = { [weak self] in self?.requestCancel() }
        canvas.onSave = { [weak self] in self?.save() }
        canvas.frame = NSRect(origin: .zero, size: frame.size)
        canvas.autoresizingMask = [.width, .height]

        let toolbar = NSHostingView(rootView: EditorToolbar(model: model, onCancel: { [weak self] in self?.requestCancel() },
                                                            onSave: { [weak self] in self?.save() }))
        toolbar.translatesAutoresizingMaskIntoConstraints = false
        canvas.addSubview(toolbar)
        let usableTop = display.geometry.usableLogicalFrame.minY - display.geometry.logicalFrame.minY
        NSLayoutConstraint.activate([
            toolbar.centerXAnchor.constraint(equalTo: canvas.centerXAnchor),
            toolbar.topAnchor.constraint(equalTo: canvas.topAnchor, constant: usableTop + 16),
        ])
        w.contentView = canvas
        model.objectWillChange.receive(on: RunLoop.main).sink { [weak canvas] _ in
            // Redraw after the change has been applied (objectWillChange fires before it).
            asyncOnMain { [weak canvas] in
                guard let canvas else { return }
                canvas.needsDisplay = true
                canvas.window?.invalidateCursorRects(for: canvas)
            }
        }.store(in: &subs)

        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        w.makeFirstResponder(canvas)
        self.window = w
        self.model = model
        self.canvas = canvas
    }

    /// Every window the editor puts on screen (today one overlay, plus any child windows). The
    /// discard alert is raised above, and makes click-through, all of them.
    var overlayWindows: [NSWindow] {
        guard let window else { return [] }
        return [window] + (window.childWindows ?? [])
    }

    func requestCancel() {
        guard let model else { return }
        if model.isDirty {
            let a = NSAlert()
            a.messageText = "Discard your layout changes?"
            a.informativeText = "The last saved layout stays in place."
            a.addButton(withTitle: "Discard")
            a.addButton(withTitle: "Keep Editing")
            // The editor sits at .statusBar, above a plain alert (.modalPanel); see OverlayAlert.
            let response = OverlayAlert.runModal(a, above: overlayWindows, on: window?.screen)
            guard response == .alertFirstButtonReturn else {
                window?.makeKeyAndOrderFront(nil)
                if let canvas { window?.makeFirstResponder(canvas) }
                return
            }
        }
        close()
    }

    func save() {
        guard let model else { return }
        do {
            let l = try model.finalLayout()
            try store.update { lib in
                lib.upsert(l)
                try lib.assign(l.id, to: l.displayKey)
            }
            close()
        } catch let e as LayoutValidationError {
            model.message = e.errorDescription
        } catch {
            model.message = (error as? LocalizedError)?.errorDescription ?? "Couldn’t save the layout."
        }
    }

    func close() {
        subs.removeAll()
        // Never leave an overlay click-through, even after a cancelled or failed discard alert.
        for w in overlayWindows {
            w.ignoresMouseEvents = false
            w.orderOut(nil)
        }
        window = nil
        model = nil
        canvas = nil
        onClose?()
    }
}
