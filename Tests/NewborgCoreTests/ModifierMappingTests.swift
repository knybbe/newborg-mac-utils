import Foundation
import XCTest
@testable import NewborgCore

/// Fixtures use the values measured on Kim's Mac (see docs/caps2ctrl.md).
enum MappingFixtures {
    static let caps = ModifierMapping.capsLock                 // 0x700000039
    static let leftCtrl = ModifierMapping.leftControl          // 0x7000000E0
    static let ctrlE4 = ModifierMapping.systemSettingsControl  // 0x7000000E4
    static let escape: Int64 = 0x7_0000_0029
    static let leftOption: Int64 = 0x7_0000_00E2
    static let leftCommand: Int64 = 0x7_0000_00E3
    static let rightCommand: Int64 = 0x7_0000_00E7
    static let fn: Int64 = 0xFF_0000_0003                       // 1095216660483

    static func pair(_ s: Int64, _ d: Int64) -> ModifierPair { ModifierPair(src: s, dst: d) }

    /// 5426-550-0 today: Caps→Ctrl(E4), E4→E7, E0→E3.
    static let razer550 = [pair(caps, ctrlE4), pair(ctrlE4, rightCommand), pair(leftCtrl, leftCommand)]
    /// A 5426-620-0 style list: an fn destination and an identity pair, no Caps entry.
    static let razer620NoCaps = [pair(leftCommand, fn), pair(leftOption, leftOption)]
}

final class ModifierMappingTests: XCTestCase {
    typealias F = MappingFixtures
    let caps = MappingFixtures.caps

    // MARK: Constants and keys

    func testConstantsMatchSystemValues() {
        XCTAssertEqual(ModifierMapping.capsLock, 30_064_771_129)
        XCTAssertEqual(ModifierMapping.leftControl, 30_064_771_296)
        XCTAssertEqual(ModifierMapping.systemSettingsControl, 30_064_771_300)
        XCTAssertEqual(F.fn, 1_095_216_660_483)
        XCTAssertEqual(ModifierMapping.controlDestinations, [30_064_771_296, 30_064_771_300])
    }

    func testPreferenceKeyAndStashKey() {
        let kb = KeyboardID(vendorID: 5426, productID: 550)
        XCTAssertEqual(kb.preferenceKey, "com.apple.keyboard.modifiermapping.5426-550-0")
        XCTAssertEqual(kb.description, "5426-550")
        XCTAssertEqual(KeyboardID(stashKey: "5426-550"), kb)
        XCTAssertEqual(KeyboardID(stashKey: "35165-16934"), KeyboardID(vendorID: 35165, productID: 16934))
        XCTAssertNil(KeyboardID(stashKey: "5426"))
        XCTAssertNil(KeyboardID(stashKey: "5426-550-0"))
        XCTAssertNil(KeyboardID(stashKey: "a-b"))
    }

    // MARK: State

    func testStateOfEmptyListIsOff() {
        XCTAssertEqual(ModifierMapping.caps2ctrlState([]), .off)
    }

    func testStateOnlyOursWithLeftOrSystemSettingsControl() {
        XCTAssertEqual(ModifierMapping.caps2ctrlState([F.pair(caps, F.ctrlE4)]), .on)
        XCTAssertEqual(ModifierMapping.caps2ctrlState([F.pair(caps, F.leftCtrl)]), .on)
    }

    func testStateOthersPlusOurs() {
        XCTAssertEqual(ModifierMapping.caps2ctrlState(F.razer550), .on)
    }

    func testStateOthersWithoutOurs() {
        XCTAssertEqual(ModifierMapping.caps2ctrlState(F.razer620NoCaps), .off)
        // E4 → E7 has Control as *source*, not Caps Lock: not Caps2Ctrl.
        XCTAssertEqual(ModifierMapping.caps2ctrlState([F.pair(F.ctrlE4, F.rightCommand)]), .off)
    }

    func testStateCapsToEscapeIsMappedElsewhere() {
        XCTAssertEqual(ModifierMapping.caps2ctrlState([F.pair(caps, F.escape)]), .capsMappedElsewhere(F.escape))
        XCTAssertEqual(ModifierMapping.caps2ctrlState([F.pair(caps, F.ctrlE4), F.pair(caps, F.escape)]),
                       .capsMappedElsewhere(F.escape))
    }

    func testStateIdentityCapsIsOff() {
        XCTAssertEqual(ModifierMapping.caps2ctrlState([F.pair(caps, caps)]), .off)
        XCTAssertEqual(ModifierMapping.caps2ctrlState([F.pair(caps, caps), F.pair(caps, F.ctrlE4)]), .on)
    }

    func testStateNonIntegerCapsDestinationIsElsewhere() {
        let odd = ModifierPair(fields: [ModifierPair.srcKey: .int(caps), ModifierPair.dstKey: .string("x")])
        XCTAssertEqual(ModifierMapping.caps2ctrlState([odd]), .capsMappedElsewhere(0))
    }

    // MARK: Enabling

    func testEnablingEmptyAppendsSystemSettingsControl() {
        let r = ModifierMapping.enabling([])
        XCTAssertEqual(r.pairs, [F.pair(caps, F.ctrlE4)])
        XCTAssertNil(r.replacedDst)
    }

    func testEnablingAppendsAfterOthersKeepingOrder() {
        let r = ModifierMapping.enabling(F.razer620NoCaps)
        XCTAssertEqual(r.pairs, F.razer620NoCaps + [F.pair(caps, F.ctrlE4)])
        XCTAssertNil(r.replacedDst)
    }

    func testEnablingReplacesCapsInPlaceAndReportsReplacedDst() {
        let before = [F.pair(F.leftCommand, F.fn), F.pair(caps, F.escape), F.pair(F.leftOption, F.leftOption)]
        let r = ModifierMapping.enabling(before)
        XCTAssertEqual(r.pairs, [F.pair(F.leftCommand, F.fn), F.pair(caps, F.ctrlE4), F.pair(F.leftOption, F.leftOption)])
        XCTAssertEqual(r.replacedDst, F.escape)
    }

    func testEnablingIdentityCapsRemembersIdentity() {
        let r = ModifierMapping.enabling([F.pair(caps, caps)])
        XCTAssertEqual(r.pairs, [F.pair(caps, F.ctrlE4)])
        XCTAssertEqual(r.replacedDst, caps)
    }

    func testEnablingDropsDuplicateCapsPairs() {
        let before = [F.pair(caps, F.escape), F.pair(F.leftCtrl, F.leftCommand), F.pair(caps, F.leftCtrl), F.pair(caps, caps)]
        let r = ModifierMapping.enabling(before)
        XCTAssertEqual(r.pairs, [F.pair(caps, F.ctrlE4), F.pair(F.leftCtrl, F.leftCommand)])
        XCTAssertEqual(r.replacedDst, F.escape)
    }

    func testEnablingLeftControlNormalisesWithoutReplacedDst() {
        let r = ModifierMapping.enabling([F.pair(caps, F.leftCtrl)])
        XCTAssertEqual(r.pairs, [F.pair(caps, F.ctrlE4)])
        XCTAssertNil(r.replacedDst)
    }

    func testEnablingKeepsExtraKeysOnEveryPair() {
        var capsPair = F.pair(caps, F.escape)
        capsPair.fields["Note"] = .string("mine")
        var other = F.pair(F.leftCtrl, F.leftCommand)
        other.fields["Flag"] = .bool(true)
        other.fields["Weight"] = .double(0.5)
        let r = ModifierMapping.enabling([other, capsPair])
        XCTAssertEqual(r.pairs[0], other)
        XCTAssertEqual(r.pairs[1].fields["Note"], .string("mine"))
        XCTAssertEqual(r.pairs[1].dst, F.ctrlE4)
    }

    func testEnablingIsIdempotent() {
        for fixture in [[], F.razer550, F.razer620NoCaps, [F.pair(caps, F.escape)], [F.pair(caps, F.leftCtrl)]] {
            let once = ModifierMapping.enabling(fixture).pairs
            let twice = ModifierMapping.enabling(once)
            XCTAssertEqual(twice.pairs, once)
            XCTAssertNil(twice.replacedDst)
            XCTAssertEqual(ModifierMapping.caps2ctrlState(once), .on)
        }
    }

    func testEnablingKimsRazer550IsUnchanged() {
        XCTAssertEqual(ModifierMapping.enabling(F.razer550).pairs, F.razer550)
    }

    // MARK: Disabling

    func testDisablingOnlyOursDeletesKeyThatDidNotExist() {
        XCTAssertNil(ModifierMapping.disabling([F.pair(caps, F.ctrlE4)], previousDst: nil, keyExistedBefore: false))
        XCTAssertNil(ModifierMapping.disabling([F.pair(caps, F.leftCtrl)], previousDst: nil, keyExistedBefore: false))
    }

    func testDisablingOnlyOursKeepsEmptyArrayWhenKeyExisted() {
        XCTAssertEqual(ModifierMapping.disabling([F.pair(caps, F.ctrlE4)], previousDst: nil, keyExistedBefore: true), [])
    }

    func testDisablingEmptyMissingKeyStaysMissing() {
        XCTAssertNil(ModifierMapping.disabling([], previousDst: nil, keyExistedBefore: false))
        XCTAssertEqual(ModifierMapping.disabling([], previousDst: nil, keyExistedBefore: true), [])
    }

    func testDisablingKimsRazer550KeepsOtherMappingsInOrder() {
        XCTAssertEqual(ModifierMapping.disabling(F.razer550, previousDst: nil, keyExistedBefore: true),
                       [F.pair(F.ctrlE4, F.rightCommand), F.pair(F.leftCtrl, F.leftCommand)])
    }

    func testDisablingRemovesDuplicatesOfBothControls() {
        let before = [F.pair(caps, F.leftCtrl), F.pair(F.leftCommand, F.fn), F.pair(caps, F.ctrlE4), F.pair(caps, F.ctrlE4)]
        XCTAssertEqual(ModifierMapping.disabling(before, previousDst: nil, keyExistedBefore: true), [F.pair(F.leftCommand, F.fn)])
    }

    func testDisablingRestoresEscapeWhereOursWas() {
        let on = [F.pair(F.leftCommand, F.fn), F.pair(caps, F.ctrlE4), F.pair(F.leftOption, F.leftOption)]
        XCTAssertEqual(ModifierMapping.disabling(on, previousDst: F.escape, keyExistedBefore: true),
                       [F.pair(F.leftCommand, F.fn), F.pair(caps, F.escape), F.pair(F.leftOption, F.leftOption)])
    }

    func testDisablingDoesNotRestoreWhenAnotherCapsPairRemains() {
        let on = [F.pair(caps, F.ctrlE4), F.pair(caps, caps)]
        XCTAssertEqual(ModifierMapping.disabling(on, previousDst: F.escape, keyExistedBefore: true), [F.pair(caps, caps)])
    }

    func testDisablingIgnoresControlAsPreviousDst() {
        XCTAssertNil(ModifierMapping.disabling([F.pair(caps, F.ctrlE4)], previousDst: F.leftCtrl, keyExistedBefore: false))
    }

    func testDisablingWithoutOursLeavesListUnchanged() {
        XCTAssertEqual(ModifierMapping.disabling(F.razer620NoCaps, previousDst: nil, keyExistedBefore: true), F.razer620NoCaps)
        let esc = [F.pair(caps, F.escape)]
        XCTAssertEqual(ModifierMapping.disabling(esc, previousDst: F.leftOption, keyExistedBefore: true), esc)
    }

    func testDisablingPreservesFnAndIdentityPairs() {
        let on = F.razer620NoCaps + [F.pair(caps, F.ctrlE4)]
        let off = ModifierMapping.disabling(on, previousDst: nil, keyExistedBefore: true)
        XCTAssertEqual(off, F.razer620NoCaps)
        XCTAssertEqual(off?.first?.dst, 1_095_216_660_483)
        XCTAssertEqual(off?.last?.src, off?.last?.dst)
    }

    func testDisablingIsIdempotent() {
        for fixture in [F.razer550, F.razer620NoCaps + [F.pair(caps, F.ctrlE4)], [F.pair(caps, F.ctrlE4)]] {
            let once = ModifierMapping.disabling(fixture, previousDst: F.escape, keyExistedBefore: true) ?? []
            let twice = ModifierMapping.disabling(once, previousDst: F.escape, keyExistedBefore: true)
            XCTAssertEqual(twice, once)
        }
    }

    // MARK: Round trip

    /// enable → disable gives back exactly the original preference (nil = key missing).
    func testRoundTripEnableThenDisableRestoresExactOriginal() {
        var escWithExtras = F.pair(caps, F.escape)
        escWithExtras.fields["Extra"] = .array([.int(1), .string("two")])
        let originals: [[ModifierPair]?] = [
            nil,
            [],
            F.razer620NoCaps,
            [F.pair(F.ctrlE4, F.rightCommand), F.pair(F.leftCtrl, F.leftCommand)],
            [F.pair(F.leftCommand, F.fn), escWithExtras, F.pair(F.leftOption, F.leftOption)],
            [F.pair(caps, caps)],
            [F.pair(caps, F.escape)],
        ]
        for original in originals {
            let (on, replaced) = ModifierMapping.enabling(original ?? [])
            XCTAssertEqual(ModifierMapping.caps2ctrlState(on), .on)
            let off = ModifierMapping.disabling(on, previousDst: replaced, keyExistedBefore: original != nil)
            XCTAssertEqual(off, original, "round trip of \(String(describing: original))")
        }
    }

    // MARK: Preference encoding

    func testStoredFromMissingValue() {
        XCTAssertEqual(ModifierMapping.stored(fromPreference: nil), .missing)
    }

    func testStoredFromPreferenceArray() {
        let raw: NSArray = [
            ["HIDKeyboardModifierMappingSrc": NSNumber(value: 30_064_771_129 as Int64),
             "HIDKeyboardModifierMappingDst": NSNumber(value: 30_064_771_300 as Int64)] as NSDictionary,
            ["HIDKeyboardModifierMappingSrc": NSNumber(value: 30_064_771_299 as Int64),
             "HIDKeyboardModifierMappingDst": NSNumber(value: 1_095_216_660_483 as Int64),
             "Comment": "kept", "On": NSNumber(value: true), "Scale": NSNumber(value: 1.5)] as NSDictionary,
        ]
        guard case .pairs(let pairs) = ModifierMapping.stored(fromPreference: raw) else { return XCTFail("not parsed") }
        XCTAssertEqual(pairs.count, 2)
        XCTAssertEqual(pairs[0], F.pair(caps, F.ctrlE4))
        XCTAssertEqual(pairs[1].dst, F.fn)
        XCTAssertEqual(pairs[1].fields["Comment"], .string("kept"))
        XCTAssertEqual(pairs[1].fields["On"], .bool(true))
        XCTAssertEqual(pairs[1].fields["Scale"], .double(1.5))
    }

    func testStoredFromEmptyArrayIsEmptyPairs() {
        XCTAssertEqual(ModifierMapping.stored(fromPreference: NSArray()), .pairs([]))
    }

    func testStoredFromUnexpectedValueIsUnrecognized() {
        XCTAssertEqual(ModifierMapping.stored(fromPreference: "text" as NSString), .unrecognized)
        XCTAssertEqual(ModifierMapping.stored(fromPreference: NSNumber(value: 1)), .unrecognized)
        XCTAssertEqual(ModifierMapping.stored(fromPreference: [NSNumber(value: 1)] as NSArray), .unrecognized)
        XCTAssertEqual(ModifierMapping.stored(fromPreference: ["a": 1] as NSDictionary), .unrecognized)
    }

    func testPreferenceValueRoundTripsLosslessly() {
        var extra = F.pair(F.leftCommand, F.fn)
        extra.fields["Nested"] = .dict(["k": .array([.bool(false), .int(-1), .data(Data([1, 2]))])])
        let pairs = F.razer550 + F.razer620NoCaps + [extra]
        let value = ModifierMapping.preferenceValue(pairs)
        XCTAssertEqual(ModifierMapping.stored(fromPreference: value), .pairs(pairs))
        let first = value[0] as? NSDictionary
        XCTAssertEqual((first?["HIDKeyboardModifierMappingSrc"] as? NSNumber)?.int64Value, 30_064_771_129)
        XCTAssertEqual((first?["HIDKeyboardModifierMappingDst"] as? NSNumber)?.int64Value, 30_064_771_300)
    }

    // MARK: hidutil

    func testHidutilArgumentsCarryTheFullList() {
        let args = ModifierMapping.hidutilArguments(for: KeyboardID(vendorID: 5426, productID: 550), pairs: F.razer550)
        XCTAssertEqual(args, [
            "property",
            "--matching", #"{"VendorID":5426,"ProductID":550}"#,
            "--set", #"{"HIDKeyboardModifierMappingPairs":[{"HIDKeyboardModifierMappingSrc":30064771129,"HIDKeyboardModifierMappingDst":30064771300},{"HIDKeyboardModifierMappingSrc":30064771300,"HIDKeyboardModifierMappingDst":30064771303},{"HIDKeyboardModifierMappingSrc":30064771296,"HIDKeyboardModifierMappingDst":30064771299}]}"#,
        ])
    }

    func testHidutilArgumentsEmptyListClearsMappings() {
        let args = ModifierMapping.hidutilArguments(for: KeyboardID(vendorID: 1133, productID: 50475), pairs: [])
        XCTAssertEqual(args.last, #"{"HIDKeyboardModifierMappingPairs":[]}"#)
        XCTAssertEqual(args[2], #"{"VendorID":1133,"ProductID":50475}"#)
    }

    func testHidutilArgumentsSkipNonIntegerEntries() {
        let odd = ModifierPair(fields: [ModifierPair.srcKey: .string("x")])
        let args = ModifierMapping.hidutilArguments(for: KeyboardID(vendorID: 1, productID: 2), pairs: [odd, F.pair(F.leftCommand, F.fn)])
        XCTAssertEqual(args.last, #"{"HIDKeyboardModifierMappingPairs":[{"HIDKeyboardModifierMappingSrc":30064771299,"HIDKeyboardModifierMappingDst":1095216660483}]}"#)
    }

    // MARK: Keyboard discovery

    func testKeyboardFromRegistryProperties() {
        XCTAssertEqual(ModifierMapping.keyboard(primaryUsagePage: 1, primaryUsage: 6, vendorID: 1452, productID: 834),
                       KeyboardID(vendorID: 1452, productID: 834))
        XCTAssertNil(ModifierMapping.keyboard(primaryUsagePage: 1, primaryUsage: 2, vendorID: 1133, productID: 50475)) // mouse
        XCTAssertNil(ModifierMapping.keyboard(primaryUsagePage: 12, primaryUsage: 1, vendorID: 1133, productID: 50475)) // consumer
        XCTAssertNil(ModifierMapping.keyboard(primaryUsagePage: 1, primaryUsage: 6, vendorID: nil, productID: 834))
        XCTAssertNil(ModifierMapping.keyboard(primaryUsagePage: nil, primaryUsage: nil, vendorID: 1452, productID: 834))
    }

    func testUniqueKeyboardsDeduplicatesAndSorts() {
        let ids = [KeyboardID(vendorID: 5426, productID: 620), KeyboardID(vendorID: 1133, productID: 50475),
                   KeyboardID(vendorID: 5426, productID: 620), KeyboardID(vendorID: 1452, productID: 834),
                   KeyboardID(vendorID: 1133, productID: 50475)]
        XCTAssertEqual(ModifierMapping.uniqueKeyboards(ids), [KeyboardID(vendorID: 1133, productID: 50475),
                                                              KeyboardID(vendorID: 1452, productID: 834),
                                                              KeyboardID(vendorID: 5426, productID: 620)])
    }

    /// Kim's internal keyboard: System Settings stored Src as a real (30064771129.0).
    func testRealSrcFromSystemSettingsCountsAsCapsLock() {
        let value: NSArray = [["HIDKeyboardModifierMappingDst": NSNumber(value: Int64(30064771300)),
                               "HIDKeyboardModifierMappingSrc": NSNumber(value: Double(30064771129))] as NSDictionary]
        guard case .pairs(let pairs) = ModifierMapping.stored(fromPreference: value) else { return XCTFail("not pairs") }
        XCTAssertEqual(ModifierMapping.caps2ctrlState(pairs), .on)
        // Turning it off removes it; turning it on again keeps the real Src untouched.
        XCTAssertEqual(ModifierMapping.disabling(pairs, previousDst: nil, keyExistedBefore: true), [])
        XCTAssertEqual(ModifierMapping.enabling(pairs).pairs, pairs)
        XCTAssertEqual(ModifierMapping.hidutilArguments(for: KeyboardID(vendorID: 1452, productID: 834), pairs: pairs).last,
                       "{\"HIDKeyboardModifierMappingPairs\":[{\"HIDKeyboardModifierMappingSrc\":30064771129,\"HIDKeyboardModifierMappingDst\":30064771300}]}")
        // A fractional real is not a key code.
        XCTAssertNil(ModifierPair.integer(.double(1.5)))
    }
}
