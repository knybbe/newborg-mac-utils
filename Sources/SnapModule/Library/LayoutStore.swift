import AppKit
import Combine
import NewborgCore
import UniformTypeIdentifiers

/// Persists the layout library to `layouts.json` and offers import/export through system panels.
@MainActor
public final class LayoutStore: ObservableObject {
    @Published public private(set) var library: LayoutLibrary
    @Published public private(set) var loadError: String?
    private let store: JSONFileStore<LayoutDocument>
    /// The state directory holding `layouts.json` (and the sidecar `display-catalog.json`).
    public let directory: URL

    public init(directory: URL = JSONFileStore<LayoutDocument>.supportDirectory()) {
        self.directory = directory
        store = JSONFileStore(url: directory.appendingPathComponent("layouts.json"),
                              decode: { try LayoutDocument.decode($0) },
                              validate: { try $0.validate() })
        do {
            library = LayoutLibrary(document: try store.load() ?? LayoutDocument())
        } catch {
            library = LayoutLibrary(document: (try? store.loadLastKnownGood()) ?? LayoutDocument())
            loadError = "Your layouts file couldn’t be read. Newborg is showing the last good copy and left the original file untouched."
        }
    }

    public func update(_ change: (inout LayoutLibrary) throws -> Void) throws {
        var next = library
        try change(&next)
        if loadError == nil { try store.save(next.document) }
        library = next
    }

    public func activeLayout(for d: DisplayInfo) -> ZoneLayout? { library.activeLayout(for: d.key) }

    // MARK: Grid transfer

    /// Saves the plan's layout as the target's active layout; returns the one-shot undo.
    @discardableResult
    public func applyGridPlan(_ plan: GridImportPlan) throws -> GridUndo {
        var undo: GridUndo?
        try update { undo = try $0.apply(plan) }
        guard let undo else { throw LayoutLibraryError.unknownLayout }
        return undo
    }

    public func undoGridChange(_ u: GridUndo) throws {
        try update { $0.undo(u) }
    }

    // MARK: Import / export

    public func exportLayouts(_ ids: [UUID]) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Newborg Layouts.json"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try library.exportDocument(layoutIds: ids).encode().write(to: url, options: .atomic) } catch {
            NSAlert(error: error).runModal()
        }
    }

    public func importLayouts() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
            if let size = attrs[.size] as? Int, size > LayoutDocument.maxBytes { throw LayoutDocumentError.tooLarge }
            let doc = try LayoutDocument.decode(Data(contentsOf: url))
            let conflicts = doc.layouts.filter { l in library.document.layouts.contains { $0.id == l.id } }
            var mode = LayoutLibrary.ImportConflict.duplicate
            if !conflicts.isEmpty {
                let a = NSAlert()
                a.messageText = "Some layouts already exist"
                a.informativeText = "\(conflicts.count) of \(doc.layouts.count) layouts in this file are already in Newborg. Replace them, or keep both?"
                a.addButton(withTitle: "Keep Both")
                a.addButton(withTitle: "Replace")
                a.addButton(withTitle: "Cancel")
                switch a.runModal() {
                case .alertFirstButtonReturn: mode = .duplicate
                case .alertSecondButtonReturn: mode = .replace
                default: return
                }
            }
            try update { try $0.importDocument(doc, onConflict: mode) }
        } catch {
            let a = NSAlert()
            a.messageText = "Couldn’t import layouts"
            a.informativeText = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            a.runModal()
        }
    }
}
