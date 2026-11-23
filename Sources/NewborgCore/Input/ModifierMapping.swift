import CoreFoundation
import Foundation

// Caps2Ctrl: Caps Lock → Control through the macOS per-keyboard modifier mapping, the same
// preference System Settings › Keyboard › Keyboard Shortcuts › Modifier Keys writes:
//
//   -currentHost global domain, key `com.apple.keyboard.modifiermapping.<VendorID>-<ProductID>-0`,
//   value = array of { HIDKeyboardModifierMappingSrc: Int, HIDKeyboardModifierMappingDst: Int, … }.
//
// Everything in this file is pure (no IOKit, no preferences, no processes) so it can be unit
// tested. The other mappings on a keyboard are kept exactly: order, identity pairs, unknown
// values and any extra keys inside the dictionaries.

/// A property-list value kept losslessly, so entries we don't understand round-trip unchanged.
public enum PlistValue: Equatable, Sendable {
    case int(Int64)
    case double(Double)
    case bool(Bool)
    case string(String)
    case data(Data)
    case date(Date)
    case array([PlistValue])
    case dict([String: PlistValue])

    /// Converts a Foundation / CoreFoundation property-list object. nil for anything that is not a
    /// property-list type (or a dictionary with non-string keys).
    public init?(propertyList value: Any) {
        switch value {
        case let s as String:
            self = .string(s)
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() {
                self = .bool(n.boolValue)
            } else if CFNumberIsFloatType(n as CFNumber) {
                self = .double(n.doubleValue)
            } else {
                self = .int(n.int64Value)
            }
        case let d as Data:
            self = .data(d)
        case let d as Date:
            self = .date(d)
        case let a as [Any]:
            var out: [PlistValue] = []
            out.reserveCapacity(a.count)
            for e in a {
                guard let v = PlistValue(propertyList: e) else { return nil }
                out.append(v)
            }
            self = .array(out)
        case let d as [String: Any]:
            var out: [String: PlistValue] = [:]
            for (k, e) in d {
                guard let v = PlistValue(propertyList: e) else { return nil }
                out[k] = v
            }
            self = .dict(out)
        default:
            return nil
        }
    }

    /// Foundation property-list object for CFPreferences.
    public var propertyList: Any {
        switch self {
        case .int(let v): return NSNumber(value: v)
        case .double(let v): return NSNumber(value: v)
        case .bool(let v): return NSNumber(value: v)
        case .string(let v): return v as NSString
        case .data(let v): return v as NSData
        case .date(let v): return v as NSDate
        case .array(let a): return a.map(\.propertyList) as NSArray
        case .dict(let d): return d.mapValues(\.propertyList) as NSDictionary
        }
    }
}

/// One `{HIDKeyboardModifierMappingSrc, HIDKeyboardModifierMappingDst, …}` dictionary. The whole
/// dictionary is kept in `fields`, so extra keys and non-integer values survive unchanged.
public struct ModifierPair: Equatable, Sendable {
    public static let srcKey = "HIDKeyboardModifierMappingSrc"
    public static let dstKey = "HIDKeyboardModifierMappingDst"

    public var fields: [String: PlistValue]

    public init(fields: [String: PlistValue]) { self.fields = fields }

    public init(src: Int64, dst: Int64) {
        fields = [Self.srcKey: .int(src), Self.dstKey: .int(dst)]
    }

    /// nil when missing or not an integer. System Settings sometimes stores these as `<real>` (seen on
    /// Kim's Mac: Src 30064771129.0), so a real with an exact integer value counts too; the stored
    /// value itself is kept as it was.
    public var src: Int64? { Self.integer(fields[Self.srcKey]) }
    public var dst: Int64? { Self.integer(fields[Self.dstKey]) }

    static func integer(_ value: PlistValue?) -> Int64? {
        switch value {
        case .int(let v)?: return v
        case .double(let d)? where d.rounded() == d && abs(d) < 9.0e15: return Int64(d)
        default: return nil
        }
    }

    /// Same dictionary (extra keys kept) with a new destination.
    public func withDst(_ dst: Int64) -> ModifierPair {
        var copy = self
        copy.fields[Self.dstKey] = .int(dst)
        return copy
    }
}

/// A keyboard as the modifier-mapping preference identifies it (decimal vendor and product ids).
public struct KeyboardID: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public var vendorID: Int
    public var productID: Int

    public init(vendorID: Int, productID: Int) {
        self.vendorID = vendorID
        self.productID = productID
    }

    /// `"<VendorID>-<ProductID>"`, also the key in our own stash.
    public var description: String { "\(vendorID)-\(productID)" }

    /// `com.apple.keyboard.modifiermapping.<VendorID>-<ProductID>-0`.
    public var preferenceKey: String { ModifierMapping.preferenceKeyPrefix + description + "-0" }

    /// Parses `description`.
    public init?(stashKey: String) {
        let parts = stashKey.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, let v = Int(parts[0]), let p = Int(parts[1]) else { return nil }
        self.init(vendorID: v, productID: p)
    }

    public static func < (a: KeyboardID, b: KeyboardID) -> Bool {
        (a.vendorID, a.productID) < (b.vendorID, b.productID)
    }
}

/// What the preference holds for one keyboard.
public enum StoredModifierMapping: Equatable, Sendable {
    /// The key does not exist.
    case missing
    case pairs([ModifierPair])
    /// The key exists but is not an array of dictionaries. Never touched.
    case unrecognized
}

/// Caps2Ctrl state of one keyboard's mapping list.
public enum Caps2CtrlState: Equatable, Sendable {
    /// Caps Lock → Left or Right Control.
    case on
    /// No Caps Lock mapping (or only the identity Caps Lock → Caps Lock).
    case off
    /// Caps Lock → something else (e.g. Escape); the first such destination.
    case capsMappedElsewhere(Int64)
}

public enum ModifierMapping {
    /// HID usage page 7 (keyboard) | usage 0x39.
    public static let capsLock: Int64 = 0x7_0000_0039
    /// Keyboard Left Control (0xE0).
    public static let leftControl: Int64 = 0x7_0000_00E0
    /// Keyboard Right Control (0xE4) — what System Settings writes when you pick “Control” for
    /// Caps Lock. We write the same value so System Settings shows it as Control.
    public static let systemSettingsControl: Int64 = 0x7_0000_00E4
    /// Destinations that count as “Caps Lock works as Control”.
    public static let controlDestinations: Set<Int64> = [leftControl, systemSettingsControl]

    public static let preferenceKeyPrefix = "com.apple.keyboard.modifiermapping."
    public static let hidutilPairsKey = "HIDKeyboardModifierMappingPairs"

    // MARK: State and merge

    static func isOurs(_ p: ModifierPair) -> Bool {
        guard p.src == capsLock, let d = p.dst else { return false }
        return controlDestinations.contains(d)
    }

    public static func caps2ctrlState(_ pairs: [ModifierPair]) -> Caps2CtrlState {
        // Caps Lock → Caps Lock is the identity: it does nothing, so it counts as off.
        let caps = pairs.filter { $0.src == capsLock && $0.dst != capsLock }
        if caps.isEmpty { return .off }
        if let other = caps.first(where: { !isOurs($0) }) {
            // A non-integer destination is reported as 0 (“something we don't recognise”).
            return .capsMappedElsewhere(other.dst ?? 0)
        }
        return .on
    }

    /// Caps Lock → Control (`systemSettingsControl`). An existing Caps Lock entry is changed in
    /// place (as System Settings does; its extra keys are kept) and further Caps Lock entries are
    /// dropped; with no Caps Lock entry, one is appended. Everything else is untouched.
    /// `replacedDst` is the previous destination of that first Caps Lock entry when it was not
    /// already Control — restore it with `disabling(_:previousDst:keyExistedBefore:)`.
    public static func enabling(_ pairs: [ModifierPair]) -> (pairs: [ModifierPair], replacedDst: Int64?) {
        var out: [ModifierPair] = []
        out.reserveCapacity(pairs.count + 1)
        var replaced: Int64?
        var placed = false
        for p in pairs {
            guard p.src == capsLock else { out.append(p); continue }
            if placed { continue }
            if let d = p.dst, !controlDestinations.contains(d) { replaced = d }
            out.append(p.withDst(systemSettingsControl))
            placed = true
        }
        if !placed { out.append(ModifierPair(src: capsLock, dst: systemSettingsControl)) }
        return (out, replaced)
    }

    /// Removes every Caps Lock → Control entry. When `previousDst` is given and no other Caps
    /// Lock entry remains, Caps Lock → `previousDst` goes back where the first removed entry was.
    /// Returns nil (delete the key) when nothing is left and the key did not exist before we first
    /// changed it; an empty array when it did.
    public static func disabling(_ pairs: [ModifierPair], previousDst: Int64?, keyExistedBefore: Bool) -> [ModifierPair]? {
        var out: [ModifierPair] = []
        out.reserveCapacity(pairs.count)
        var firstRemoved: (index: Int, pair: ModifierPair)?
        for p in pairs {
            if isOurs(p) {
                if firstRemoved == nil { firstRemoved = (out.count, p) }
                continue
            }
            out.append(p)
        }
        if let prev = previousDst, !controlDestinations.contains(prev), let first = firstRemoved,
           !out.contains(where: { $0.src == capsLock }) {
            out.insert(first.pair.withDst(prev), at: first.index)
        }
        if out.isEmpty && !keyExistedBefore { return nil }
        return out
    }

    // MARK: Preference and hidutil encoding

    /// Reads a `CFPreferencesCopyValue` result.
    public static func stored(fromPreference value: Any?) -> StoredModifierMapping {
        guard let value else { return .missing }
        guard case .array(let items)? = PlistValue(propertyList: value) else { return .unrecognized }
        var pairs: [ModifierPair] = []
        pairs.reserveCapacity(items.count)
        for item in items {
            guard case .dict(let d) = item else { return .unrecognized }
            pairs.append(ModifierPair(fields: d))
        }
        return .pairs(pairs)
    }

    /// The array to hand to `CFPreferencesSetValue`.
    public static func preferenceValue(_ pairs: [ModifierPair]) -> NSArray {
        pairs.map { $0.fields.mapValues(\.propertyList) as NSDictionary } as NSArray
    }

    /// Arguments for `/usr/bin/hidutil` that make `pairs` (the keyboard's full list) live at once.
    /// Entries without integer Src and Dst are not HID mappings and are left out.
    public static func hidutilArguments(for keyboard: KeyboardID, pairs: [ModifierPair]) -> [String] {
        let list = pairs.compactMap { p -> String? in
            guard let s = p.src, let d = p.dst else { return nil }
            return "{\"\(ModifierPair.srcKey)\":\(s),\"\(ModifierPair.dstKey)\":\(d)}"
        }
        return [
            "property",
            "--matching", "{\"VendorID\":\(keyboard.vendorID),\"ProductID\":\(keyboard.productID)}",
            "--set", "{\"\(hidutilPairsKey)\":[\(list.joined(separator: ","))]}",
        ]
    }

    // MARK: Keyboard discovery

    /// A keyboard from IORegistry properties: Generic Desktop (1) / Keyboard (6) primary usage
    /// with both ids present.
    public static func keyboard(primaryUsagePage: Int?, primaryUsage: Int?, vendorID: Int?, productID: Int?) -> KeyboardID? {
        guard primaryUsagePage == 1, primaryUsage == 6, let v = vendorID, let p = productID else { return nil }
        return KeyboardID(vendorID: v, productID: p)
    }

    /// One entry per vendor-product (a receiver or a keyboard can expose several HID services),
    /// sorted for stable output.
    public static func uniqueKeyboards(_ ids: [KeyboardID]) -> [KeyboardID] {
        Array(Set(ids)).sorted()
    }
}
