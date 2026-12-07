import Foundation
import NewborgCore

/// Friendly errors for reading, checking and placing a clipboard grid (docs/snap-grid-format.md).
public enum SnapGridError: Error, Equatable, LocalizedError {
    case empty
    case tooLarge
    case notAGrid
    case newerSchema(Int)
    case malformed(String)
    case invalidDisplay(String)
    case usableOutsideScreen
    case invalidLayout(LayoutValidationError)
    case pixelSizeMismatch(String)
    case tooSmall
    case doesNotFit(LayoutValidationError)

    public var errorDescription: String? {
        switch self {
        case .empty:
            return "The clipboard is empty. Use Copy Grid in Newborg first, then paste."
        case .tooLarge:
            return "The clipboard text is larger than 1 MB, so it isn’t a Newborg snap grid."
        case .notAGrid:
            return "The clipboard doesn’t contain a Newborg snap grid. Use Copy Grid in Newborg Mac Utils or Newborg Win Utils first."
        case .newerSchema(let v):
            return "This grid was made by a newer version of Newborg (grid format \(v)). Update Newborg Mac Utils to paste it."
        case .malformed(let why):
            return "The snap grid on the clipboard is damaged (\(why)). Copy it again."
        case .invalidDisplay(let why):
            return "The snap grid on the clipboard describes an impossible screen (\(why))."
        case .usableOutsideScreen:
            return "The snap grid on the clipboard is damaged: its usable area reaches outside the screen."
        case .invalidLayout(let e):
            return "The snap grid on the clipboard isn’t valid: \(e.errorDescription ?? "invalid layout")"
        case .pixelSizeMismatch(let sentence):
            return sentence
        case .tooSmall:
            return "This grid can’t be fitted to this screen: a zone would become too small."
        case .doesNotFit(let e):
            return "This grid can’t be fitted to this screen: \(e.errorDescription ?? "invalid layout")"
        }
    }
}

/// The `display` object of a clipboard grid. `vendorId`/`productId`/`scalePercent` are informational only.
public struct SnapGridDisplay: Codable, Hashable, Sendable {
    public static let maxPixels = 32768

    public var pixelWidth: Int
    public var pixelHeight: Int
    public var logicalWidth: Int
    public var logicalHeight: Int
    public var rotationDegrees: Int
    public var vendorId: UInt32?
    public var productId: UInt32?
    public var scalePercent: Int?

    public init(pixelWidth: Int, pixelHeight: Int, logicalWidth: Int, logicalHeight: Int, rotationDegrees: Int = 0,
                vendorId: UInt32? = nil, productId: UInt32? = nil, scalePercent: Int? = nil) {
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.logicalWidth = logicalWidth
        self.logicalHeight = logicalHeight
        self.rotationDegrees = rotationDegrees
        self.vendorId = vendorId
        self.productId = productId
        self.scalePercent = scalePercent
    }

    public init(key: DisplayLayoutKey) {
        self.init(pixelWidth: key.pixelWidth, pixelHeight: key.pixelHeight,
                  logicalWidth: key.logicalWidth, logicalHeight: key.logicalHeight,
                  rotationDegrees: key.rotationDegrees, vendorId: key.vendorId, productId: key.productId)
    }

    private enum CodingKeys: String, CodingKey {
        case pixelWidth, pixelHeight, logicalWidth, logicalHeight, rotationDegrees, vendorId, productId, scalePercent
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pixelWidth = try c.decode(Int.self, forKey: .pixelWidth)
        pixelHeight = try c.decode(Int.self, forKey: .pixelHeight)
        logicalWidth = try c.decode(Int.self, forKey: .logicalWidth)
        logicalHeight = try c.decode(Int.self, forKey: .logicalHeight)
        rotationDegrees = try c.decodeIfPresent(Int.self, forKey: .rotationDegrees) ?? 0
        // Informational only: a strange value here never makes a grid unreadable.
        vendorId = (try? c.decodeIfPresent(UInt32.self, forKey: .vendorId)) ?? nil
        productId = (try? c.decodeIfPresent(UInt32.self, forKey: .productId)) ?? nil
        scalePercent = (try? c.decodeIfPresent(Int.self, forKey: .scalePercent)) ?? nil
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(pixelWidth, forKey: .pixelWidth)
        try c.encode(pixelHeight, forKey: .pixelHeight)
        try c.encode(logicalWidth, forKey: .logicalWidth)
        try c.encode(logicalHeight, forKey: .logicalHeight)
        try c.encode(rotationDegrees, forKey: .rotationDegrees)
        try c.encodeIfPresent(vendorId, forKey: .vendorId)
        try c.encodeIfPresent(productId, forKey: .productId)
        try c.encodeIfPresent(scalePercent, forKey: .scalePercent)
    }

    public var pixelSizeLabel: String { "\(pixelWidth) × \(pixelHeight) px" }
}

/// The `layout` object of a clipboard grid: a `ZoneLayout` without `id` and `displayKey`.
public struct SnapGridLayout: Codable, Hashable, Sendable {
    public var name: String
    public var usableRect: PixelRect
    public var zones: [Zone]

    public init(name: String, usableRect: PixelRect, zones: [Zone]) {
        self.name = name
        self.usableRect = usableRect
        self.zones = zones
    }

    public init(_ l: ZoneLayout) { self.init(name: l.name, usableRect: l.usableRect, zones: l.zones) }
}

/// One grid of one display, as plain UTF-8 JSON (`newborg-snap-grid`, schema 1). Shared with
/// Newborg Win Utils; see docs/snap-grid-format.md. Carries no machine-specific data.
public struct SnapGridTransfer: Codable, Hashable, Sendable {
    public static let formatName = "newborg-snap-grid"
    public static let schema = 1
    public static let maxBytes = 1024 * 1024
    public static let maxDisplayNameLength = 120
    public static let unknownDisplayName = "Unknown display"

    public var format: String
    public var schemaVersion: Int
    public var app: String?
    public var appVersion: String?
    public var platform: String?
    public var displayName: String?
    public var display: SnapGridDisplay
    public var layout: SnapGridLayout

    public init(app: String? = "Newborg Mac Utils", appVersion: String? = nil, platform: String? = "macOS",
                displayName: String?, display: SnapGridDisplay, layout: SnapGridLayout) {
        self.format = Self.formatName
        self.schemaVersion = Self.schema
        self.app = app
        self.appVersion = appVersion
        self.platform = platform
        self.displayName = Self.cleanName(displayName)
        self.display = display
        self.layout = layout
    }

    /// A grid for one saved layout. `displayName` is trimmed and capped at 120 characters.
    public init(layout: ZoneLayout, displayName: String?, appVersion: String?) {
        self.init(appVersion: appVersion, displayName: displayName,
                  display: SnapGridDisplay(key: layout.displayKey), layout: SnapGridLayout(layout))
    }

    private static func cleanName(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return String(t.prefix(maxDisplayNameLength))
    }

    /// The source screen's name for messages ("Unknown display" when missing).
    public var sourceName: String { Self.cleanName(displayName) ?? Self.unknownDisplayName }

    // MARK: Encode

    public func encode() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try e.encode(self)
    }

    public func encodedString() throws -> String {
        String(decoding: try encode(), as: UTF8.self)
    }

    // MARK: Decode

    public static func decode(_ text: String) throws -> SnapGridTransfer {
        guard text.utf8.count <= maxBytes else { throw SnapGridError.tooLarge }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw SnapGridError.empty }
        return try decode(data: Data(trimmed.utf8))
    }

    public static func decode(data: Data) throws -> SnapGridTransfer {
        guard data.count <= maxBytes else { throw SnapGridError.tooLarge }
        guard let text = String(data: data, encoding: .utf8) else { throw SnapGridError.notAGrid }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw SnapGridError.empty }
        let body = Data(trimmed.utf8)
        let looksLikeGrid = trimmed.contains(formatName)

        // 1. Probe format and schema before the strict decode, so the error names the real problem.
        let object: Any
        do { object = try JSONSerialization.jsonObject(with: body) } catch {
            throw looksLikeGrid ? SnapGridError.malformed("not valid JSON") : SnapGridError.notAGrid
        }
        guard let dict = object as? [String: Any], let format = dict["format"] as? String, format == formatName else {
            throw SnapGridError.notAGrid
        }
        guard let version = dict["schemaVersion"] as? Int else {
            throw SnapGridError.malformed("missing or invalid schemaVersion")
        }
        if version > schema { throw SnapGridError.newerSchema(version) }
        guard version == schema else { throw SnapGridError.malformed("schemaVersion \(version)") }

        // 2. Strict decode (integer rectangles; missing required fields are malformed).
        let grid: SnapGridTransfer
        do { grid = try JSONDecoder().decode(SnapGridTransfer.self, from: body) } catch {
            throw SnapGridError.malformed(describe(error))
        }
        try grid.validate()
        return grid
    }

    /// Spec decode validation: display sizes, usable rect inside the screen, layout geometry.
    public func validate() throws {
        guard format == Self.formatName else { throw SnapGridError.notAGrid }
        if schemaVersion > Self.schema { throw SnapGridError.newerSchema(schemaVersion) }
        guard schemaVersion == Self.schema else { throw SnapGridError.malformed("schemaVersion \(schemaVersion)") }
        let d = display
        let range = 1...SnapGridDisplay.maxPixels
        guard range.contains(d.pixelWidth), range.contains(d.pixelHeight) else {
            throw SnapGridError.invalidDisplay("pixel size \(d.pixelWidth) × \(d.pixelHeight)")
        }
        guard range.contains(d.logicalWidth), range.contains(d.logicalHeight) else {
            throw SnapGridError.invalidDisplay("logical size \(d.logicalWidth) × \(d.logicalHeight)")
        }
        guard [0, 90, 180, 270].contains(d.rotationDegrees) else {
            throw SnapGridError.invalidDisplay("rotation \(d.rotationDegrees)°")
        }
        let screen = PixelRect(x: 0, y: 0, width: d.pixelWidth, height: d.pixelHeight)
        guard layout.usableRect.isPositive, screen.contains(layout.usableRect) else { throw SnapGridError.usableOutsideScreen }
        do { try zoneLayout(id: UUID(), key: sourceKey).validate(minZoneSize: 1) } catch let e as LayoutValidationError {
            throw SnapGridError.invalidLayout(e)
        }
    }

    /// A layout key describing the source screen (vendor/model 0 when not given). Informational:
    /// compatibility uses pixel size only.
    public var sourceKey: DisplayLayoutKey {
        DisplayLayoutKey(vendorId: display.vendorId ?? 0, productId: display.productId ?? 0,
                         pixelWidth: display.pixelWidth, pixelHeight: display.pixelHeight,
                         logicalWidth: display.logicalWidth, logicalHeight: display.logicalHeight,
                         rotationDegrees: display.rotationDegrees)
    }

    /// The carried grid as a `ZoneLayout` for a given key (exact rectangles, no placement).
    public func zoneLayout(id: UUID = UUID(), key: DisplayLayoutKey) -> ZoneLayout {
        ZoneLayout(id: id, name: layout.name, displayKey: key, usableRect: layout.usableRect, zones: layout.zones)
    }

    private static func describe(_ error: Error) -> String {
        if let d = error as? DecodingError {
            switch d {
            case .dataCorrupted(let c), .typeMismatch(_, let c), .valueNotFound(_, let c):
                let path = c.codingPath.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
                return path.isEmpty ? "unreadable value" : "unreadable “\(path)”"
            case .keyNotFound(let k, let c):
                let path = (c.codingPath.map { $0.intValue.map(String.init) ?? $0.stringValue } + [k.stringValue]).joined(separator: ".")
                return "missing “\(path)”"
            @unknown default: return "unreadable"
            }
        }
        return "unreadable"
    }
}
