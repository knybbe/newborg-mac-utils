import Foundation
import NewborgCore

/// One snap target: an integer rectangle in the display's pixel canvas.
public struct Zone: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var rect: PixelRect
    public init(id: String, rect: PixelRect) { self.id = id; self.rect = rect }
}

public enum LayoutValidationError: Error, Equatable, LocalizedError {
    case emptyName
    case noZones
    case tooManyZones
    case nonPositive(String)
    case outOfBounds(String)
    case overlap(String, String)
    case duplicateId(String)
    case tooSmall(String)

    public var errorDescription: String? {
        switch self {
        case .emptyName: return "The layout needs a name."
        case .noZones: return "Add at least one zone."
        case .tooManyZones: return "A layout can have at most \(ZoneLayout.maxZones) zones."
        case .nonPositive(let z): return "Zone “\(z)” has no width or height."
        case .outOfBounds(let z): return "Zone “\(z)” reaches outside the usable desktop."
        case .overlap(let a, let b): return "Zones “\(a)” and “\(b)” overlap."
        case .duplicateId(let z): return "Two zones share the id “\(z)”."
        case .tooSmall(let z): return "Zone “\(z)” is too small."
        }
    }
}

public struct ZoneLayout: Codable, Hashable, Sendable, Identifiable {
    public static let maxZones = 256

    public var id: UUID
    public var name: String
    public var displayKey: DisplayLayoutKey
    /// Usable desktop (menu bar and Dock excluded) in pixels when the layout was saved.
    public var usableRect: PixelRect
    public var zones: [Zone]

    public init(id: UUID = UUID(), name: String, displayKey: DisplayLayoutKey, usableRect: PixelRect, zones: [Zone]) {
        self.id = id
        self.name = name
        self.displayKey = displayKey
        self.usableRect = usableRect
        self.zones = zones
    }

    public func zone(_ id: String) -> Zone? { zones.first { $0.id == id } }

    /// Validates the stored geometry exactly; never fixes it up.
    public func validate(minZoneSize: Int = 1) throws {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { throw LayoutValidationError.emptyName }
        if zones.isEmpty { throw LayoutValidationError.noZones }
        if zones.count > Self.maxZones { throw LayoutValidationError.tooManyZones }
        var seen = Set<String>()
        for z in zones {
            if z.id.isEmpty || !seen.insert(z.id).inserted { throw LayoutValidationError.duplicateId(z.id) }
            if !z.rect.isPositive { throw LayoutValidationError.nonPositive(z.id) }
            if !usableRect.contains(z.rect) { throw LayoutValidationError.outOfBounds(z.id) }
            if z.rect.width < minZoneSize || z.rect.height < minZoneSize { throw LayoutValidationError.tooSmall(z.id) }
        }
        for i in zones.indices {
            for j in zones.indices where j > i {
                if zones[i].rect.intersects(zones[j].rect) {
                    throw LayoutValidationError.overlap(zones[i].id, zones[j].id)
                }
            }
        }
    }

    /// True when every zone still fits inside a (possibly changed) usable rectangle.
    public func fits(in usable: PixelRect) -> Bool {
        zones.allSatisfy { usable.contains($0.rect) }
    }

    /// Returns a fresh zone id not used in this layout.
    public func nextZoneId() -> String {
        var n = zones.count + 1
        let ids = Set(zones.map(\.id))
        while ids.contains("zone-\(n)") { n += 1 }
        return "zone-\(n)"
    }
}

public struct LayoutAssignment: Codable, Hashable, Sendable {
    public var displayKey: DisplayLayoutKey
    public var layoutId: UUID
    public init(displayKey: DisplayLayoutKey, layoutId: UUID) {
        self.displayKey = displayKey
        self.layoutId = layoutId
    }
}

public enum LayoutDocumentError: Error, Equatable, LocalizedError {
    case tooLarge
    case unsupportedSchema(Int)
    case unsupportedCoordinateSpace(String)
    case tooManyLayouts
    case invalidLayout(String, LayoutValidationError)
    case duplicateLayoutId
    case danglingAssignment
    case malformed(String)

    public var errorDescription: String? {
        switch self {
        case .tooLarge: return "The file is larger than 5 MB."
        case .unsupportedSchema(let v): return "This file uses layout format version \(v), which this version of Newborg Mac Utils cannot read."
        case .unsupportedCoordinateSpace(let s): return "Unknown coordinate space “\(s)”."
        case .tooManyLayouts: return "A file can contain at most \(LayoutDocument.maxLayouts) layouts."
        case .invalidLayout(let name, let e): return "Layout “\(name)”: \(e.errorDescription ?? "invalid")"
        case .duplicateLayoutId: return "Two layouts share the same id."
        case .danglingAssignment: return "A screen is assigned to a layout that is not in the file."
        case .malformed(let m): return "The file is not a valid layout document (\(m))."
        }
    }
}

/// The v1 on-disk and exchange format (`layouts.json` and exported files).
public struct LayoutDocument: Codable, Hashable, Sendable {
    public static let schema = 1
    public static let coordinateSpaceName = "display-mode-pixels-top-left"
    public static let maxBytes = 5 * 1024 * 1024
    public static let maxLayouts = 100

    public var schemaVersion: Int
    public var coordinateSpace: String
    public var layouts: [ZoneLayout]
    public var assignments: [LayoutAssignment]

    public init(layouts: [ZoneLayout] = [], assignments: [LayoutAssignment] = []) {
        self.schemaVersion = Self.schema
        self.coordinateSpace = Self.coordinateSpaceName
        self.layouts = layouts
        self.assignments = assignments
    }

    private struct Probe: Decodable { var schemaVersion: Int }

    public static func decode(_ data: Data) throws -> LayoutDocument {
        guard data.count <= maxBytes else { throw LayoutDocumentError.tooLarge }
        let decoder = JSONDecoder()
        let probe: Probe
        do { probe = try decoder.decode(Probe.self, from: data) } catch { throw LayoutDocumentError.malformed(describe(error)) }
        guard probe.schemaVersion == schema else { throw LayoutDocumentError.unsupportedSchema(probe.schemaVersion) }
        let doc: LayoutDocument
        do { doc = try decoder.decode(LayoutDocument.self, from: data) } catch { throw LayoutDocumentError.malformed(describe(error)) }
        try doc.validate()
        return doc
    }

    public func validate() throws {
        guard coordinateSpace == Self.coordinateSpaceName else { throw LayoutDocumentError.unsupportedCoordinateSpace(coordinateSpace) }
        guard layouts.count <= Self.maxLayouts else { throw LayoutDocumentError.tooManyLayouts }
        guard Set(layouts.map(\.id)).count == layouts.count else { throw LayoutDocumentError.duplicateLayoutId }
        for l in layouts {
            do { try l.validate() } catch let e as LayoutValidationError { throw LayoutDocumentError.invalidLayout(l.name, e) }
        }
        let ids = Set(layouts.map(\.id))
        for a in assignments where !ids.contains(a.layoutId) { throw LayoutDocumentError.danglingAssignment }
    }

    public func encode() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try e.encode(self)
    }

    private static func describe(_ error: Error) -> String {
        if let d = error as? DecodingError {
            switch d {
            case .dataCorrupted(let c), .typeMismatch(_, let c), .valueNotFound(_, let c):
                let path = c.codingPath.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
                return path.isEmpty ? c.debugDescription : "\(path): \(c.debugDescription)"
            case .keyNotFound(let k, _): return "missing “\(k.stringValue)”"
            @unknown default: return "\(d)"
            }
        }
        return error.localizedDescription
    }
}
