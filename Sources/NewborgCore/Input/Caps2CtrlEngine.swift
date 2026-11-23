import Foundation

/// The system side of Caps2Ctrl: connected keyboards, the per-keyboard modifier-mapping preference
/// and `hidutil`. The app supplies the live implementation; tests supply a fake.
public protocol ModifierMappingSystem: Sendable {
    /// Connected keyboards, one per vendor-product.
    func connectedKeyboards() -> [KeyboardID]
    func storedMapping(for keyboard: KeyboardID) -> StoredModifierMapping
    /// Writes the preference; nil deletes the key. false when it could not be saved.
    func setStoredMapping(_ pairs: [ModifierPair]?, for keyboard: KeyboardID) -> Bool
    /// Makes `pairs` live on the keyboard now (the preference applies from the next attach/login).
    func activate(_ pairs: [ModifierPair], on keyboard: KeyboardID) -> Bool
}

/// What we remember per keyboard the first time we change it, so turning Caps2Ctrl off puts the
/// preference back exactly as it was.
public struct Caps2CtrlStashEntry: Codable, Equatable, Sendable {
    public var keyExistedBefore: Bool
    public var previousCapsDst: Int64?
    /// Caps Lock was already Control (e.g. set in System Settings) when the user turned Caps2Ctrl on
    /// here, so turning it off leaves that keyboard as it was. Optional so older stashes decode.
    public var wasAlreadyOn: Bool?

    public init(keyExistedBefore: Bool, previousCapsDst: Int64?, wasAlreadyOn: Bool? = nil) {
        self.keyExistedBefore = keyExistedBefore
        self.previousCapsDst = previousCapsDst
        self.wasAlreadyOn = wasAlreadyOn
    }
}

public protocol Caps2CtrlStash: Sendable {
    func load() -> [KeyboardID: Caps2CtrlStashEntry]
    func save(_ entries: [KeyboardID: Caps2CtrlStashEntry])
}

/// The stash in our own defaults domain (`fi.iki.kny.NewborgMacUtils`, key `caps2ctrl.stash`),
/// a JSON string keyed by `"<VendorID>-<ProductID>"`. Never in the global domain.
public struct UserDefaultsCaps2CtrlStash: Caps2CtrlStash {
    public static let key = "caps2ctrl.stash"
    private let suiteName: String?

    /// nil = `UserDefaults.standard`.
    public init(suiteName: String? = nil) { self.suiteName = suiteName }

    private var defaults: UserDefaults { suiteName.flatMap { UserDefaults(suiteName: $0) } ?? .standard }

    public func load() -> [KeyboardID: Caps2CtrlStashEntry] {
        // A JSON string, so `defaults read fi.iki.kny.NewborgMacUtils caps2ctrl.stash` is readable.
        guard let data = defaults.string(forKey: Self.key).map({ Data($0.utf8) }),
              let raw = try? JSONDecoder().decode([String: Caps2CtrlStashEntry].self, from: data) else { return [:] }
        var out: [KeyboardID: Caps2CtrlStashEntry] = [:]
        for (k, v) in raw {
            if let id = KeyboardID(stashKey: k) { out[id] = v }
        }
        return out
    }

    public func save(_ entries: [KeyboardID: Caps2CtrlStashEntry]) {
        if entries.isEmpty { defaults.removeObject(forKey: Self.key); return }
        var raw: [String: Caps2CtrlStashEntry] = [:]
        for (k, v) in entries { raw[k.description] = v }
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        if let data = try? enc.encode(raw) { defaults.set(String(decoding: data, as: UTF8.self), forKey: Self.key) }
    }
}

/// Caps2Ctrl across the connected keyboards, for the Settings toggle.
public struct Caps2CtrlStatus: Equatable, Sendable {
    public var connected: Int
    public var on: Int
    /// Keyboards we tried to change but could not (preference not saved, or unrecognised value).
    public var failed: Int

    public init(connected: Int, on: Int, failed: Int = 0) {
        self.connected = connected
        self.on = on
        self.failed = failed
    }

    /// The toggle shows On only when every connected keyboard has Caps Lock → Control.
    public var allOn: Bool { connected > 0 && on == connected }

    /// One-line note under the toggle, or nil.
    public var note: String? {
        if failed > 0 {
            return "Couldn’t change \(failed) keyboard\(failed == 1 ? "" : "s"). Try again, or use System Settings › Keyboard › Modifier Keys."
        }
        if connected == 0 { return "No keyboards found." }
        if on > 0 && on < connected { return "On for \(on) of \(connected) connected keyboards." }
        return nil
    }
}

/// Applies and removes Caps2Ctrl. Synchronous and blocking (preferences, `hidutil`): call it on a
/// background queue, one operation at a time. Only connected keyboards are read or written.
public struct Caps2CtrlEngine: Sendable {
    public let system: any ModifierMappingSystem
    public let stash: any Caps2CtrlStash

    public init(system: any ModifierMappingSystem, stash: any Caps2CtrlStash) {
        self.system = system
        self.stash = stash
    }

    /// Reads only.
    public func status() -> Caps2CtrlStatus {
        let keyboards = system.connectedKeyboards()
        let on = keyboards.filter { state(of: system.storedMapping(for: $0)) == .on }.count
        return Caps2CtrlStatus(connected: keyboards.count, on: on)
    }

    /// Caps Lock → Control on every connected keyboard that lacks it. Keyboards that already have
    /// it (ours or set in System Settings) are left alone and remembered as already on.
    public func enable() -> Caps2CtrlStatus {
        let keyboards = system.connectedKeyboards()
        var entries = stash.load()
        var on = 0, failed = 0
        for kb in keyboards {
            let stored = system.storedMapping(for: kb)
            let current: [ModifierPair]
            switch stored {
            case .unrecognized: failed += 1; continue
            case .missing: current = []
            case .pairs(let p): current = p
            }
            if ModifierMapping.caps2ctrlState(current) == .on {
                if entries[kb] == nil {
                    // Remember it was already on, so turning Caps2Ctrl off here restores exactly this.
                    entries[kb] = Caps2CtrlStashEntry(keyExistedBefore: stored != .missing, previousCapsDst: nil,
                                                      wasAlreadyOn: true)
                    stash.save(entries)
                }
                on += 1
                continue
            }
            let (merged, replaced) = ModifierMapping.enabling(current)
            if entries[kb] == nil {
                // Remember the original before the first write, so an interrupted run can still be undone.
                entries[kb] = Caps2CtrlStashEntry(keyExistedBefore: stored != .missing, previousCapsDst: replaced)
                stash.save(entries)
            }
            guard system.setStoredMapping(merged, for: kb) else { failed += 1; continue }
            _ = system.activate(merged, on: kb)
            on += 1
        }
        return Caps2CtrlStatus(connected: keyboards.count, on: on, failed: failed)
    }

    /// Removes Caps Lock → Control from every connected keyboard, restoring a previous Caps Lock
    /// mapping from the stash, and deleting the key when it did not exist before we created it.
    /// Keyboards that already had Caps Lock → Control when Caps2Ctrl was turned on here keep it, so
    /// on → off restores the earlier state exactly. Keyboards we never saw get it removed.
    public func disable() -> Caps2CtrlStatus {
        let keyboards = system.connectedKeyboards()
        var entries = stash.load()
        let before = entries
        var on = 0, failed = 0
        for kb in keyboards {
            let stored = system.storedMapping(for: kb)
            let current: [ModifierPair]
            switch stored {
            case .unrecognized: failed += 1; continue
            case .missing: current = []
            case .pairs(let p): current = p
            }
            let entry = entries[kb]
            if entry?.wasAlreadyOn == true {
                // It was Control before the user turned Caps2Ctrl on here: put back = leave as is.
                entries[kb] = nil
                on += ModifierMapping.caps2ctrlState(current) == .on ? 1 : 0
                continue
            }
            guard ModifierMapping.caps2ctrlState(current) == .on else {
                // Nothing of ours left (e.g. changed in System Settings meanwhile): forget, don't touch.
                entries[kb] = nil
                continue
            }
            // Caps → Control set elsewhere (no stash): the key exists now, so keep it (maybe empty).
            let result = ModifierMapping.disabling(current,
                                                   previousDst: entry?.previousCapsDst,
                                                   keyExistedBefore: entry?.keyExistedBefore ?? (stored != .missing))
            guard system.setStoredMapping(result, for: kb) else { failed += 1; on += 1; continue }
            _ = system.activate(result ?? [], on: kb)
            entries[kb] = nil
        }
        if entries != before { stash.save(entries) }
        return Caps2CtrlStatus(connected: keyboards.count, on: on, failed: failed)
    }

    private func state(of stored: StoredModifierMapping) -> Caps2CtrlState {
        if case .pairs(let p) = stored { return ModifierMapping.caps2ctrlState(p) }
        return .off
    }
}
