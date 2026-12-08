import Foundation
import NewborgCore

public struct DisplayCatalogEntry: Codable, Hashable, Sendable {
    public var key: DisplayLayoutKey
    public var name: String
    public init(key: DisplayLayoutKey, name: String) { self.key = key; self.name = name }
}

/// `display-catalog.json`: the remembered names of screens, keyed like `layouts.json`.
public struct DisplayCatalogDocument: Codable, Hashable, Sendable {
    public var schemaVersion: Int
    public var displays: [DisplayCatalogEntry]
    public init(displays: [DisplayCatalogEntry] = []) {
        self.schemaVersion = DisplayCatalog.schema
        self.displays = displays
    }
}

/// Sidecar name catalog next to `layouts.json` (docs/snap-grid-format.md). Missing file = empty.
/// A corrupt file is treated as empty and left untouched until a real update replaces it.
/// Written only when a name is new or changed; at most 200 entries, oldest evicted.
public struct DisplayCatalog: Equatable, Sendable {
    public static let fileName = "display-catalog.json"
    public static let schema = 1
    public static let maxEntries = 200
    public static let maxNameLength = 120
    /// Larger files are ignored as corrupt (200 entries are a few tens of KB).
    public static let maxBytes = 1024 * 1024

    public let url: URL
    /// Oldest first.
    public private(set) var entries: [DisplayCatalogEntry]
    /// True when the file existed but could not be read (it is kept as it is).
    public private(set) var loadedCorrupt: Bool
    /// The last write failed; the next `record` retries even without a change.
    private var needsSave = false

    public init(directory: URL) {
        url = directory.appendingPathComponent(Self.fileName)
        entries = []
        loadedCorrupt = false
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        if let doc = Self.read(url) {
            entries = Self.normalized(doc.displays)
        } else {
            loadedCorrupt = true
        }
    }

    private static func read(_ url: URL) -> DisplayCatalogDocument? {
        guard let raw = try? Data(contentsOf: url), raw.count <= maxBytes else { return nil }
        // Tolerate a UTF-8 byte-order mark (some Windows editors add one).
        let data = raw.starts(with: [0xEF, 0xBB, 0xBF]) ? raw.dropFirst(3) : raw
        guard let doc = try? JSONDecoder().decode(DisplayCatalogDocument.self, from: data),
              doc.schemaVersion == schema else { return nil }
        return doc
    }

    /// Trims names, drops blank ones and keeps one entry per key (the last one wins).
    private static func normalized(_ list: [DisplayCatalogEntry]) -> [DisplayCatalogEntry] {
        var out: [DisplayCatalogEntry] = []
        for e in list {
            guard let name = clean(e.name) else { continue }
            out.removeAll { $0.key == e.key }
            out.append(DisplayCatalogEntry(key: e.key, name: name))
        }
        if out.count > maxEntries { out.removeFirst(out.count - maxEntries) }
        return out
    }

    private static func clean(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : String(t.prefix(maxNameLength))
    }

    public func name(for key: DisplayLayoutKey) -> String? {
        entries.last { $0.key == key }?.name
    }

    /// Remembers the names of the connected screens. Returns true when the catalog changed (and a
    /// write was attempted). Nothing is written when every name is already known.
    @discardableResult
    public mutating func record(_ seen: [(key: DisplayLayoutKey, name: String)]) -> Bool {
        var next = entries
        var changed = false
        var current = Set<DisplayLayoutKey>()
        for s in seen {
            // Identical screens share a key: the first one connected names it.
            guard let name = Self.clean(s.name), current.insert(s.key).inserted else { continue }
            if let i = next.firstIndex(where: { $0.key == s.key }) {
                if next[i].name == name { continue }
                next.remove(at: i)
            }
            next.append(DisplayCatalogEntry(key: s.key, name: name))
            changed = true
        }
        // Evict the oldest entries that are not connected right now.
        var i = 0
        while next.count > Self.maxEntries && i < next.count {
            if current.contains(next[i].key) { i += 1 } else { next.remove(at: i) }
        }
        guard changed || needsSave else { return false }
        entries = next
        do {
            try save()
            needsSave = false
            loadedCorrupt = false
        } catch {
            needsSave = true
        }
        return changed
    }

    /// Atomic write: temp file in the same directory, then replace (as JSONFileStore does).
    public func save() throws {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try e.encode(DisplayCatalogDocument(displays: entries))
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        try data.write(to: tmp, options: .atomic)
        do {
            if fm.fileExists(atPath: url.path) {
                _ = try fm.replaceItemAt(url, withItemAt: tmp)
            } else {
                try fm.moveItem(at: tmp, to: url)
            }
        } catch {
            try? fm.removeItem(at: tmp)
            throw error
        }
    }
}
