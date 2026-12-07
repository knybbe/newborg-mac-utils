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

/// A saved screen (layout key) that is not connected right now.
public struct InactiveDisplay: Identifiable, Hashable, Sendable {
    public static let fallbackTitle = "Saved screen"

    public var key: DisplayLayoutKey
    /// Remembered name from `display-catalog.json`, if any.
    public var name: String?
    /// Its grid: the assigned layout, else the first saved layout for the key.
    public var layout: ZoneLayout

    public init(key: DisplayLayoutKey, name: String?, layout: ZoneLayout) {
        self.key = key
        self.name = name
        self.layout = layout
    }

    public var id: DisplayLayoutKey { key }
    public var title: String { name ?? Self.fallbackTitle }
    public var pixelSizeLabel: String { key.pixelSizeLabel }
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

    /// Connected display keys a layout may be copied to (same pixel size; not itself).
    public func copyTargets(for layout: ZoneLayout, among keys: [DisplayLayoutKey]) -> [DisplayLayoutKey] {
        keys.filter { $0 != layout.displayKey && $0.isCopyCompatible(with: layout.displayKey) }
    }

    /// Plans a copy of a saved layout to another key with the same pixel size (spec algorithm):
    /// exact rectangles when they fit `usableRect` (default: the source's usable rect), otherwise
    /// proportional edge scaling so no zone sits under the menu bar or Dock.
    public func copyPlan(_ layoutId: UUID, to key: DisplayLayoutKey, targetName: String = "that screen",
                         usableRect: PixelRect? = nil, sourceName: String = "Saved screen") throws -> GridImportPlan {
        guard let src = document.layouts.first(where: { $0.id == layoutId }) else { throw LayoutLibraryError.unknownLayout }
        return try GridImportPlan.make(layout: src, sourceName: sourceName, targetKey: key, targetName: targetName,
                                       targetUsable: usableRect ?? src.usableRect, current: activeLayout(for: key))
    }

    /// Clones a layout to another key with the same pixel size (see `copyPlan`). The copy becomes
    /// the key's active layout only when it has none yet. Throws without changes when refused.
    @discardableResult
    public mutating func copy(_ layoutId: UUID, to key: DisplayLayoutKey, usableRect: PixelRect? = nil) throws -> ZoneLayout {
        let plan = try copyPlan(layoutId, to: key, usableRect: usableRect)
        upsert(plan.layout)
        if activeLayout(for: key) == nil { try assign(plan.layout.id, to: key) }
        return plan.layout
    }

    /// Saved screens that are not connected now: each distinct key in layouts or assignments that
    /// equals no connected key, in order of first appearance. Grid = assigned layout, else the first
    /// saved layout for the key. Names come from the display catalog.
    public func inactiveDisplays(connected: [DisplayLayoutKey], catalog: DisplayCatalog) -> [InactiveDisplay] {
        let live = Set(connected)
        var seen = Set<DisplayLayoutKey>()
        var result: [InactiveDisplay] = []
        let keys = document.layouts.map(\.displayKey) + document.assignments.map(\.displayKey)
        for key in keys where !live.contains(key) && seen.insert(key).inserted {
            guard let grid = activeLayout(for: key) ?? layouts(for: key).first else { continue }
            result.append(InactiveDisplay(key: key, name: catalog.name(for: key), layout: grid))
        }
        return result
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
