import Foundation
import NewborgCore

public enum LayoutLibraryError: Error, Equatable, LocalizedError {
    case unknownLayout
    case incompatibleDisplay(String)

    public var errorDescription: String? {
        switch self {
        case .unknownLayout: return "That layout no longer exists."
        case .incompatibleDisplay(let why): return "This screen can’t use that layout. \(why)."
        }
    }
}

/// All saved layouts and which one is active for each display key. Pure value type.
public struct LayoutLibrary: Equatable, Sendable {
    public var document: LayoutDocument

    public init(document: LayoutDocument = LayoutDocument()) { self.document = document }

    public func layouts(for key: DisplayLayoutKey) -> [ZoneLayout] {
        document.layouts.filter { $0.displayKey == key }
    }

    public func activeLayout(for key: DisplayLayoutKey) -> ZoneLayout? {
        if let a = document.assignments.first(where: { $0.displayKey == key }),
           let l = document.layouts.first(where: { $0.id == a.layoutId }) {
            return l
        }
        return nil
    }

    public mutating func upsert(_ layout: ZoneLayout) {
        if let i = document.layouts.firstIndex(where: { $0.id == layout.id }) {
            document.layouts[i] = layout
        } else {
            document.layouts.append(layout)
        }
    }

    public mutating func assign(_ layoutId: UUID, to key: DisplayLayoutKey) throws {
        guard document.layouts.contains(where: { $0.id == layoutId && $0.displayKey == key }) else {
            throw LayoutLibraryError.unknownLayout
        }
        document.assignments.removeAll { $0.displayKey == key }
        document.assignments.append(LayoutAssignment(displayKey: key, layoutId: layoutId))
    }

    public mutating func remove(_ layoutId: UUID) {
        document.layouts.removeAll { $0.id == layoutId }
        document.assignments.removeAll { $0.layoutId == layoutId }
    }

    /// Connected display keys a layout may be copied to (same canvas, scaling, rotation; not itself).
    public func copyTargets(for layout: ZoneLayout, among keys: [DisplayLayoutKey]) -> [DisplayLayoutKey] {
        keys.filter { $0 != layout.displayKey && $0.isCopyCompatible(with: layout.displayKey) }
    }

    /// Clones exact integer rectangles to another compatible key. Never scales or clips.
    @discardableResult
    public mutating func copy(_ layoutId: UUID, to key: DisplayLayoutKey, usableRect: PixelRect? = nil) throws -> ZoneLayout {
        guard let src = document.layouts.first(where: { $0.id == layoutId }) else { throw LayoutLibraryError.unknownLayout }
        if let why = src.displayKey.copyIncompatibilityReason(to: key) { throw LayoutLibraryError.incompatibleDisplay(why) }
        if let u = usableRect, !src.fits(in: u) {
            throw LayoutLibraryError.incompatibleDisplay("Some zones would sit under the menu bar or Dock on that screen")
        }
        var copy = src
        copy.id = UUID()
        copy.displayKey = key
        if let u = usableRect { copy.usableRect = u }
        upsert(copy)
        if activeLayout(for: key) == nil { try assign(copy.id, to: key) }
        return copy
    }

    /// Export only the selected layouts (and their assignments); no machine-specific data.
    public func exportDocument(layoutIds: [UUID]) -> LayoutDocument {
        let ls = document.layouts.filter { layoutIds.contains($0.id) }
        let ids = Set(ls.map(\.id))
        return LayoutDocument(layouts: ls, assignments: document.assignments.filter { ids.contains($0.layoutId) })
    }

    public enum ImportConflict: Sendable { case replace, duplicate }

    /// Merge an imported, already validated document. Conflicting ids are replaced or duplicated.
    /// Imported assignments are not applied; the user picks the active layout per screen.
    public mutating func importDocument(_ doc: LayoutDocument, onConflict: ImportConflict) throws {
        var next = self
        for var l in doc.layouts {
            if next.document.layouts.contains(where: { $0.id == l.id }) && onConflict == .duplicate {
                l.id = UUID()
                l.name += " (imported)"
            }
            next.upsert(l)
        }
        try next.document.validate()
        self = next
    }
}
