import Foundation
import XCTest
@testable import NewborgCore

/// In-memory preferences + hidutil. Single-threaded test use only.
final class FakeMappingSystem: ModifierMappingSystem, @unchecked Sendable {
    var connected: [KeyboardID]
    /// Absent key = preference missing.
    var store: [KeyboardID: StoredModifierMapping]
    var failWrites: Set<KeyboardID> = []
    private(set) var writes: [KeyboardID] = []
    private(set) var activations: [(KeyboardID, [ModifierPair])] = []

    init(connected: [KeyboardID], store: [KeyboardID: StoredModifierMapping]) {
        self.connected = connected
        self.store = store
    }

    func connectedKeyboards() -> [KeyboardID] { connected }
    func storedMapping(for keyboard: KeyboardID) -> StoredModifierMapping { store[keyboard] ?? .missing }

    func setStoredMapping(_ pairs: [ModifierPair]?, for keyboard: KeyboardID) -> Bool {
        if failWrites.contains(keyboard) { return false }
        writes.append(keyboard)
        store[keyboard] = pairs.map { .pairs($0) }
        return true
    }

    func activate(_ pairs: [ModifierPair], on keyboard: KeyboardID) -> Bool {
        activations.append((keyboard, pairs))
        return true
    }
}

final class FakeStash: Caps2CtrlStash, @unchecked Sendable {
    var entries: [KeyboardID: Caps2CtrlStashEntry] = [:]
    private(set) var saves = 0
    func load() -> [KeyboardID: Caps2CtrlStashEntry] { entries }
    func save(_ entries: [KeyboardID: Caps2CtrlStashEntry]) { self.entries = entries; saves += 1 }
}

final class Caps2CtrlEngineTests: XCTestCase {
    typealias F = MappingFixtures

    // Kim's Mac: connected keyboards and stored keys (two of them for disconnected keyboards).
    let internalKB = KeyboardID(vendorID: 1452, productID: 834)
    let razer620 = KeyboardID(vendorID: 5426, productID: 620)
    let logiReceiver = KeyboardID(vendorID: 1133, productID: 50475)
    let ax68 = KeyboardID(vendorID: 35165, productID: 16934)
    let logiOther = KeyboardID(vendorID: 1133, productID: 50504)   // disconnected
    let razer550 = KeyboardID(vendorID: 5426, productID: 550)      // disconnected

    func kimsMac() -> (FakeMappingSystem, FakeStash) {
        let system = FakeMappingSystem(
            connected: [internalKB, razer620, logiReceiver, ax68],
            store: [
                internalKB: .pairs([F.pair(F.caps, F.ctrlE4)]),
                razer620: .pairs(F.razer620NoCaps + [F.pair(F.caps, F.ctrlE4)]),
                logiOther: .pairs([F.pair(F.caps, F.ctrlE4)]),
                razer550: .pairs(F.razer550),
            ])
        return (system, FakeStash())
    }

    func testStatusCountsConnectedKeyboardsOnly() {
        let (system, stash) = kimsMac()
        let s = Caps2CtrlEngine(system: system, stash: stash).status()
        XCTAssertEqual(s, Caps2CtrlStatus(connected: 4, on: 2))
        XCTAssertFalse(s.allOn)
        XCTAssertEqual(s.note, "On for 2 of 4 keyboards.")
        XCTAssertTrue(system.writes.isEmpty)
        XCTAssertTrue(system.activations.isEmpty)
    }

    func testEnableWritesOnlyConnectedKeyboardsLackingIt() {
        let (system, stash) = kimsMac()
        let before = system.store
        let s = Caps2CtrlEngine(system: system, stash: stash).enable()
        XCTAssertEqual(s, Caps2CtrlStatus(connected: 4, on: 4))
        XCTAssertTrue(s.allOn)
        XCTAssertNil(s.note)
        XCTAssertEqual(Set(system.writes), [logiReceiver, ax68])
        XCTAssertEqual(system.store[logiReceiver], .pairs([F.pair(F.caps, F.ctrlE4)]))
        XCTAssertEqual(system.store[ax68], .pairs([F.pair(F.caps, F.ctrlE4)]))
        // Already-mapped and disconnected keyboards are untouched.
        for kb in [internalKB, razer620, logiOther, razer550] { XCTAssertEqual(system.store[kb], before[kb]) }
        XCTAssertEqual(stash.entries, [logiReceiver: Caps2CtrlStashEntry(keyExistedBefore: false, previousCapsDst: nil),
                                       ax68: Caps2CtrlStashEntry(keyExistedBefore: false, previousCapsDst: nil)])
    }

    func testEnableActivatesTheFullMergedList() {
        let system = FakeMappingSystem(connected: [razer620], store: [razer620: .pairs(F.razer620NoCaps)])
        _ = Caps2CtrlEngine(system: system, stash: FakeStash()).enable()
        XCTAssertEqual(system.activations.count, 1)
        XCTAssertEqual(system.activations.first?.0, razer620)
        XCTAssertEqual(system.activations.first?.1, F.razer620NoCaps + [F.pair(F.caps, F.ctrlE4)])
    }

    func testEnableIsIdempotent() {
        let (system, stash) = kimsMac()
        let engine = Caps2CtrlEngine(system: system, stash: stash)
        _ = engine.enable()
        let writes = system.writes.count
        let entries = stash.entries
        XCTAssertEqual(engine.enable(), Caps2CtrlStatus(connected: 4, on: 4))
        XCTAssertEqual(system.writes.count, writes)
        XCTAssertEqual(stash.entries, entries)
    }

    func testFirstStashEntryIsKeptAcrossReenable() {
        let kb = ax68
        let system = FakeMappingSystem(connected: [kb], store: [kb: .pairs([F.pair(F.caps, F.escape)])])
        let stash = FakeStash()
        let engine = Caps2CtrlEngine(system: system, stash: stash)
        _ = engine.enable()
        XCTAssertEqual(stash.entries[kb], Caps2CtrlStashEntry(keyExistedBefore: true, previousCapsDst: F.escape))
        // Someone removes ours in System Settings; auto-apply puts it back; the original is still remembered.
        system.store[kb] = .pairs([])
        _ = engine.enable()
        XCTAssertEqual(stash.entries[kb], Caps2CtrlStashEntry(keyExistedBefore: true, previousCapsDst: F.escape))
        _ = engine.disable()
        XCTAssertEqual(system.store[kb], .pairs([F.pair(F.caps, F.escape)]))
    }

    func testEnableThenDisableRestoresPreferencesExactly() {
        let kbs = [KeyboardID(vendorID: 1, productID: 1), KeyboardID(vendorID: 2, productID: 2),
                   KeyboardID(vendorID: 3, productID: 3), KeyboardID(vendorID: 4, productID: 4)]
        let original: [KeyboardID: StoredModifierMapping] = [
            // kbs[0]: key missing
            kbs[1]: .pairs([]),
            kbs[2]: .pairs(F.razer620NoCaps),
            kbs[3]: .pairs([F.pair(F.leftCommand, F.fn), F.pair(F.caps, F.escape), F.pair(F.leftOption, F.leftOption)]),
        ]
        let system = FakeMappingSystem(connected: kbs, store: original)
        let stash = FakeStash()
        let engine = Caps2CtrlEngine(system: system, stash: stash)
        XCTAssertEqual(engine.enable(), Caps2CtrlStatus(connected: 4, on: 4))
        XCTAssertEqual(engine.disable(), Caps2CtrlStatus(connected: 4, on: 0))
        XCTAssertEqual(system.store, original)
        XCTAssertNil(system.store[kbs[0]], "key we created is deleted again")
        XCTAssertTrue(stash.entries.isEmpty)
        XCTAssertEqual(system.activations.last?.1, [F.pair(F.leftCommand, F.fn), F.pair(F.caps, F.escape), F.pair(F.leftOption, F.leftOption)])
    }

    /// Kim's real situation: Caps → Control already set in System Settings on two of four keyboards.
    /// The toggle reads ON; turning it on maps the rest; off removes Caps → Control everywhere
    /// (other mappings stay) and deletes the keys Newborg created.
    func testKimsMacReadsOnAndOffRemovesCapsEverywhere() {
        let (system, stash) = kimsMac()
        let engine = Caps2CtrlEngine(system: system, stash: stash)
        let before = engine.status()
        XCTAssertTrue(before.isOn)
        XCTAssertFalse(before.allOn)
        XCTAssertEqual(before.note, "On for 2 of 4 keyboards.")
        XCTAssertEqual(engine.enable(), Caps2CtrlStatus(connected: 4, on: 4))
        XCTAssertEqual(engine.disable(), Caps2CtrlStatus(connected: 4, on: 0))
        XCTAssertEqual(system.store[internalKB], .pairs([]))
        XCTAssertEqual(system.store[razer620], .pairs(F.razer620NoCaps))
        XCTAssertNil(system.store[logiReceiver])
        XCTAssertNil(system.store[ax68])
        XCTAssertFalse(engine.status().isOn)
        XCTAssertTrue(stash.entries.isEmpty)
    }

    // MARK: Reading the state (toggle ON whenever Caps Lock is already Control)

    func testStatusNoneMappedIsOff() {
        let system = FakeMappingSystem(connected: [internalKB, ax68], store: [internalKB: .pairs(F.razer620NoCaps)])
        let s = Caps2CtrlEngine(system: system, stash: FakeStash()).status()
        XCTAssertEqual(s, Caps2CtrlStatus(connected: 2, on: 0))
        XCTAssertFalse(s.isOn)
        XCTAssertNil(s.note)
    }

    func testStatusSomeMappedIsOnWithNote() {
        let system = FakeMappingSystem(connected: [internalKB, ax68, logiReceiver],
                                       store: [internalKB: .pairs([F.pair(F.caps, F.ctrlE4)])])
        let s = Caps2CtrlEngine(system: system, stash: FakeStash()).status()
        XCTAssertTrue(s.isOn)
        XCTAssertEqual(s.note, "On for 1 of 3 keyboards.")
    }

    func testStatusAllMappedIsOnWithoutNote() {
        let system = FakeMappingSystem(connected: [internalKB, ax68],
                                       store: [internalKB: .pairs([F.pair(F.caps, F.ctrlE4)]),
                                               ax68: .pairs([F.pair(F.caps, ModifierMapping.leftControl)])])
        let s = Caps2CtrlEngine(system: system, stash: FakeStash()).status()
        XCTAssertTrue(s.isOn)
        XCTAssertTrue(s.allOn)
        XCTAssertNil(s.note)
    }

    func testStatusRightControlCountsAsOn() {
        let system = FakeMappingSystem(connected: [ax68], store: [ax68: .pairs([F.pair(F.caps, 0x7_0000_00E4)])])
        XCTAssertTrue(Caps2CtrlEngine(system: system, stash: FakeStash()).status().isOn)
    }

    func testStatusLeftControlCountsAsOn() {
        let system = FakeMappingSystem(connected: [ax68], store: [ax68: .pairs([F.pair(F.caps, 0x7_0000_00E0)])])
        XCTAssertTrue(Caps2CtrlEngine(system: system, stash: FakeStash()).status().isOn)
    }

    /// System Settings stored Src as a <real> on Kim's built-in keyboard; that must read as ON.
    func testStatusRealNumberFormatCountsAsOn() {
        let value: NSArray = [["HIDKeyboardModifierMappingDst": NSNumber(value: Int64(30064771300)),
                               "HIDKeyboardModifierMappingSrc": NSNumber(value: Double(30064771129))] as NSDictionary]
        let stored = ModifierMapping.stored(fromPreference: value)
        let system = FakeMappingSystem(connected: [internalKB, ax68], store: [internalKB: stored])
        let s = Caps2CtrlEngine(system: system, stash: FakeStash()).status()
        XCTAssertTrue(s.isOn)
        XCTAssertEqual(s.note, "On for 1 of 2 keyboards.")
        // And Dst stored as a real too.
        let both: NSArray = [["HIDKeyboardModifierMappingDst": NSNumber(value: Double(30064771296)),
                              "HIDKeyboardModifierMappingSrc": NSNumber(value: Double(30064771129))] as NSDictionary]
        guard case .pairs(let p) = ModifierMapping.stored(fromPreference: both) else { return XCTFail("not pairs") }
        XCTAssertEqual(ModifierMapping.caps2ctrlState(p), .on)
    }

    func testOffRestoresRecordedNonControlMappingElseDefault() {
        let system = FakeMappingSystem(connected: [ax68, logiReceiver],
                                       store: [ax68: .pairs([F.pair(F.caps, F.escape)])])
        let engine = Caps2CtrlEngine(system: system, stash: FakeStash())
        _ = engine.enable()
        _ = engine.disable()
        XCTAssertEqual(system.store[ax68], .pairs([F.pair(F.caps, F.escape)]), "earlier Caps → Escape is back")
        XCTAssertNil(system.store[logiReceiver], "no earlier mapping: default (key removed again)")
    }

    func testOlderStashWithoutWasAlreadyOnDecodes() throws {
        let json = #"{"keyExistedBefore":true,"previousCapsDst":null}"#
        let e = try JSONDecoder().decode(Caps2CtrlStashEntry.self, from: Data(json.utf8))
        XCTAssertEqual(e, Caps2CtrlStashEntry(keyExistedBefore: true, previousCapsDst: nil))
        XCTAssertNil(e.wasAlreadyOn)
    }

    func testDisableNeverTouchesDisconnectedKeyboards() {
        let (system, stash) = kimsMac()
        stash.entries[razer550] = Caps2CtrlStashEntry(keyExistedBefore: false, previousCapsDst: nil)
        let s = Caps2CtrlEngine(system: system, stash: stash).disable()
        XCTAssertEqual(s, Caps2CtrlStatus(connected: 4, on: 0))
        XCTAssertEqual(system.store[razer550], .pairs(F.razer550))
        XCTAssertEqual(system.store[logiOther], .pairs([F.pair(F.caps, F.ctrlE4)]))
        XCTAssertFalse(system.writes.contains(razer550))
        XCTAssertFalse(system.writes.contains(logiOther))
        XCTAssertEqual(stash.entries, [razer550: Caps2CtrlStashEntry(keyExistedBefore: false, previousCapsDst: nil)])
    }

    func testDisableCapsSetInSystemSettingsKeepsTheKey() {
        let (system, stash) = kimsMac()
        _ = Caps2CtrlEngine(system: system, stash: stash).disable()
        // No stash for these: the key existed, so it stays (empty or with the other mappings).
        XCTAssertEqual(system.store[internalKB], .pairs([]))
        XCTAssertEqual(system.store[razer620], .pairs(F.razer620NoCaps))
        XCTAssertEqual(Set(system.writes), [internalKB, razer620])
    }

    func testDisableForgetsStashWhenOursWasAlreadyRemoved() {
        let system = FakeMappingSystem(connected: [ax68], store: [ax68: .pairs([F.pair(F.caps, F.leftOption)])])
        let stash = FakeStash()
        stash.entries[ax68] = Caps2CtrlStashEntry(keyExistedBefore: false, previousCapsDst: F.escape)
        _ = Caps2CtrlEngine(system: system, stash: stash).disable()
        XCTAssertEqual(system.store[ax68], .pairs([F.pair(F.caps, F.leftOption)]))
        XCTAssertTrue(system.writes.isEmpty)
        XCTAssertTrue(system.activations.isEmpty)
        XCTAssertTrue(stash.entries.isEmpty)
    }

    func testUnrecognizedValueIsNeverWritten() {
        let system = FakeMappingSystem(connected: [ax68], store: [ax68: .unrecognized])
        let engine = Caps2CtrlEngine(system: system, stash: FakeStash())
        XCTAssertEqual(engine.enable(), Caps2CtrlStatus(connected: 1, on: 0, failed: 1))
        XCTAssertEqual(engine.disable(), Caps2CtrlStatus(connected: 1, on: 0, failed: 1))
        XCTAssertTrue(system.writes.isEmpty)
        XCTAssertEqual(system.store[ax68], .unrecognized)
    }

    func testWriteFailureIsReportedAndNotActivated() {
        let system = FakeMappingSystem(connected: [ax68, logiReceiver], store: [:])
        system.failWrites = [ax68]
        let stash = FakeStash()
        let s = Caps2CtrlEngine(system: system, stash: stash).enable()
        XCTAssertEqual(s, Caps2CtrlStatus(connected: 2, on: 1, failed: 1))
        XCTAssertEqual(s.note, "Couldn’t change 1 keyboard. Try again, or use System Settings › Keyboard › Modifier Keys.")
        XCTAssertEqual(system.activations.map { $0.0 }, [logiReceiver])
        // The original is stashed before the write, so a later retry/undo still knows it.
        XCTAssertEqual(stash.entries[ax68], Caps2CtrlStashEntry(keyExistedBefore: false, previousCapsDst: nil))
    }

    func testDisableWithNothingConnected() {
        let system = FakeMappingSystem(connected: [], store: [razer550: .pairs(F.razer550)])
        let s = Caps2CtrlEngine(system: system, stash: FakeStash()).disable()
        XCTAssertEqual(s, Caps2CtrlStatus(connected: 0, on: 0))
        XCTAssertEqual(s.note, "No keyboards found.")
        XCTAssertFalse(s.allOn)
        XCTAssertTrue(system.writes.isEmpty)
    }

    func testStatusNotes() {
        XCTAssertNil(Caps2CtrlStatus(connected: 4, on: 4).note)
        XCTAssertNil(Caps2CtrlStatus(connected: 4, on: 0).note)
        XCTAssertEqual(Caps2CtrlStatus(connected: 4, on: 2).note, "On for 2 of 4 keyboards.")
        XCTAssertEqual(Caps2CtrlStatus(connected: 3, on: 1, failed: 2).note,
                       "Couldn’t change 2 keyboards. Try again, or use System Settings › Keyboard › Modifier Keys.")
        XCTAssertTrue(Caps2CtrlStatus(connected: 1, on: 1).allOn)
    }

    func testUserDefaultsStashRoundTrip() {
        let suite = "fi.iki.kny.NewborgMacUtils.tests.caps2ctrl.\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let stash = UserDefaultsCaps2CtrlStash(suiteName: suite)
        XCTAssertTrue(stash.load().isEmpty)
        let entries = [ax68: Caps2CtrlStashEntry(keyExistedBefore: false, previousCapsDst: nil),
                       razer620: Caps2CtrlStashEntry(keyExistedBefore: true, previousCapsDst: F.escape)]
        stash.save(entries)
        XCTAssertEqual(stash.load(), entries)
        stash.save([:])
        XCTAssertNil(UserDefaults(suiteName: suite)?.object(forKey: UserDefaultsCaps2CtrlStash.key))
    }
}

final class AppSettingsCaps2CtrlTests: XCTestCase {
    func testDefaultIsOff() {
        XCTAssertFalse(AppSettings().caps2ctrl.autoApply)
    }

    /// A 0.1.12 settings.json (no `caps2ctrl`) must still load, not trip the “couldn’t be read” banner.
    func testDecodesOlderSettingsWithoutCaps2Ctrl() throws {
        let json = #"{"enabledModules":{"displays":true,"screenshot":true,"snap":false,"windowMenu":true},"menuHotKey":{"keyCode":46,"modifiers":6144},"onboardingCompleted":true,"playSounds":false,"schemaVersion":1,"showSnapDimensions":true,"snapModifier":"option"}"#
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        XCTAssertFalse(s.caps2ctrl.autoApply)
        XCTAssertEqual(s.snapModifier, .option)
        XCTAssertFalse(s.playSounds)
        XCTAssertTrue(s.onboardingCompleted)
        XCTAssertEqual(s.enabledModules["snap"], false)
    }

    func testDecodesEmptyObjectToDefaults() throws {
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)), AppSettings())
    }

    func testCaps2CtrlRoundTrip() throws {
        var s = AppSettings()
        s.caps2ctrl.autoApply = true
        let data = try JSONEncoder().encode(s)
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: data), s)
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        XCTAssertEqual((obj?["caps2ctrl"] as? [String: Any])?["autoApply"] as? Bool, true)
    }

    func testWrongTypeStillFails() {
        XCTAssertThrowsError(try JSONDecoder().decode(AppSettings.self, from: Data(#"{"playSounds":"yes"}"#.utf8)))
    }
}
