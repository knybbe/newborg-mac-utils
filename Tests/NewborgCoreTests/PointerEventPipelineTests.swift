import AppKit
import XCTest
@testable import NewborgCore

@MainActor
final class PointerEventPipelineTests: XCTestCase {
    let shift = UInt64(NSEvent.ModifierFlags.shift.rawValue)

    func testBothDisableTypesMustReenable() {
        XCTAssertTrue(PointerEventPipeline.mustReenable(.tapDisabledByTimeout))
        XCTAssertTrue(PointerEventPipeline.mustReenable(.tapDisabledByUserInput))
        for t: CGEventType in [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .flagsChanged, .keyDown, .null] {
            XCTAssertFalse(PointerEventPipeline.mustReenable(t))
        }
    }

    func testDisableEventReenablesImmediatelyAndIsNotDelivered() {
        var reenables = 0, delivered = 0
        let p = PointerEventPipeline(reenableTap: { reenables += 1 }, sink: { _ in delivered += 1 })
        XCTAssertFalse(p.ingest(type: .tapDisabledByTimeout, timestamp: 0, location: nil, flags: 0, source: .tap))
        XCTAssertFalse(p.ingest(type: .tapDisabledByUserInput, timestamp: 0, location: nil, flags: 0, source: .tap))
        XCTAssertEqual(reenables, 2)
        XCTAssertEqual(delivered, 0)
    }

    func testFlagBitLayoutsMatch() {
        // The pipeline reads CGEventFlags raw bits as NSEvent.ModifierFlags.
        XCTAssertEqual(CGEventFlags.maskShift.rawValue, UInt64(NSEvent.ModifierFlags.shift.rawValue))
        XCTAssertEqual(CGEventFlags.maskAlternate.rawValue, UInt64(NSEvent.ModifierFlags.option.rawValue))
        XCTAssertEqual(CGEventFlags.maskCommand.rawValue, UInt64(NSEvent.ModifierFlags.command.rawValue))
        XCTAssertEqual(CGEventFlags.maskControl.rawValue, UInt64(NSEvent.ModifierFlags.control.rawValue))
    }

    func testEscapeOnlyAmongKeys() {
        XCTAssertEqual(PointerEventPipeline.kind(for: .keyDown, keyCode: 53), .escape)
        XCTAssertNil(PointerEventPipeline.kind(for: .keyDown, keyCode: 0))
        XCTAssertNil(PointerEventPipeline.kind(for: .rightMouseDown, keyCode: 0))
    }

    func testTapAndLocalCopyDeliveredOnce() {
        var kinds: [PointerMonitor.Kind] = []
        let p = PointerEventPipeline(sink: { kinds.append($0.kind) })
        XCTAssertTrue(p.ingest(type: .leftMouseDragged, timestamp: 100, location: .zero, flags: 0, source: .tap))
        XCTAssertFalse(p.ingest(type: .leftMouseDragged, timestamp: 100, location: .zero, flags: 0, source: .local))
        // Local copy first, then the tap copy: still once.
        XCTAssertTrue(p.ingest(type: .leftMouseUp, timestamp: 200, location: .zero, flags: 0, source: .local))
        XCTAssertFalse(p.ingest(type: .leftMouseUp, timestamp: 200, location: .zero, flags: 0, source: .tap))
        // Same timestamp, different kind, and unknown timestamps are distinct events.
        XCTAssertTrue(p.ingest(type: .flagsChanged, timestamp: 200, location: nil, flags: 0, source: .tap))
        XCTAssertTrue(p.ingest(type: .leftMouseDown, timestamp: 0, location: .zero, flags: 0, source: .local))
        XCTAssertTrue(p.ingest(type: .leftMouseDown, timestamp: 0, location: .zero, flags: 0, source: .local))
        XCTAssertEqual(kinds, [.dragged, .up, .flags, .down, .down])
    }

    func testGlobalAndTapCopyDeliveredOnce() {
        // During a drag the global monitor and the drag tap both see events sent to other apps.
        var kinds: [PointerMonitor.Kind] = []
        let p = PointerEventPipeline(sink: { kinds.append($0.kind) })
        XCTAssertTrue(p.ingest(type: .leftMouseDragged, timestamp: 10, location: .zero, flags: 0, source: .global))
        XCTAssertFalse(p.ingest(type: .leftMouseDragged, timestamp: 10, location: .zero, flags: 0, source: .tap))
        XCTAssertTrue(p.ingest(type: .leftMouseUp, timestamp: 11, location: .zero, flags: 0, source: .tap))
        XCTAssertFalse(p.ingest(type: .leftMouseUp, timestamp: 11, location: .zero, flags: 0, source: .global))
        XCTAssertFalse(p.ingest(type: .leftMouseUp, timestamp: 11, location: .zero, flags: 0, source: .local))
        XCTAssertEqual(kinds, [.dragged, .up])
    }

    func testModifiersComeFromEventNotCache() {
        var live: NSEvent.ModifierFlags = []
        var last: PointerMonitor.Event?
        let p = PointerEventPipeline(liveModifiers: { live }, sink: { last = $0 })
        p.ingest(type: .flagsChanged, timestamp: 1, location: nil, flags: shift, source: .tap)
        XCTAssertEqual(last?.modifiers, .shift)
        p.ingest(type: .flagsChanged, timestamp: 2, location: nil, flags: 0, source: .tap)
        XCTAssertEqual(last?.modifiers, []) // released: no stale shift
        // Mouse event without flags: consult the live state, which can change between events.
        live = .shift
        p.ingest(type: .leftMouseDragged, timestamp: 3, location: .zero, flags: 0, source: .tap)
        XCTAssertEqual(last?.modifiers, .shift)
        live = []
        p.ingest(type: .leftMouseDragged, timestamp: 4, location: .zero, flags: 0, source: .tap)
        XCTAssertEqual(last?.modifiers, [])
        // A flags event never falls back to live state.
        live = .shift
        p.ingest(type: .flagsChanged, timestamp: 5, location: nil, flags: 0, source: .tap)
        XCTAssertEqual(last?.modifiers, [])
        // Device-dependent / non-modifier bits are dropped.
        p.ingest(type: .leftMouseDragged, timestamp: 6, location: .zero, flags: shift | 0x2 | 0x100, source: .tap)
        XCTAssertEqual(last?.modifiers, .shift)
    }

    func testLocationFromMouseEventElseCurrentPointer() {
        var last: PointerMonitor.Event?
        let p = PointerEventPipeline(currentLocation: { CGPoint(x: 9, y: 9) }, sink: { last = $0 })
        p.ingest(type: .leftMouseDragged, timestamp: 1, location: CGPoint(x: 1, y: 2), flags: 0, source: .tap)
        XCTAssertEqual(last?.location, CGPoint(x: 1, y: 2))
        p.ingest(type: .leftMouseUp, timestamp: 2, location: nil, flags: 0, source: .local)
        XCTAssertEqual(last?.location, CGPoint(x: 9, y: 9))
        p.ingest(type: .flagsChanged, timestamp: 3, location: CGPoint(x: 1, y: 2), flags: 0, source: .tap)
        XCTAssertEqual(last?.location, CGPoint(x: 9, y: 9))
    }

    /// Long session: thousands of mixed events from tap and local monitor, duplicated copies, and
    /// periodic tap disables. Every distinct event is delivered exactly once, in order, with the
    /// modifiers it carried, and delivery continues after every re-enable.
    func testSoakLongSessionWithDisablesAndDuplicates() {
        var reenables = 0
        var got: [(PointerMonitor.Kind, Bool)] = []
        let p = PointerEventPipeline(reenableTap: { reenables += 1 }, liveModifiers: { [] },
                                     currentLocation: { .zero }, sink: { got.append(($0.kind, $0.modifiers.contains(.shift))) })
        var expected: [(PointerMonitor.Kind, Bool)] = []
        var ts: UInt64 = 1_000
        var expectedReenables = 0
        var fed = 0

        func send(_ type: CGEventType, _ kind: PointerMonitor.Kind, shift held: Bool, keyCode: Int64 = 0,
                  duplicate: Bool = false) {
            ts += 7
            let flags = held ? shift : 0
            let src: PointerEventPipeline.Source = fed % 5 == 0 ? .local : .tap
            XCTAssertTrue(p.ingest(type: type, timestamp: ts, location: CGPoint(x: Double(fed % 1000), y: 1),
                                   flags: flags, keyCode: keyCode, source: src))
            if duplicate {
                XCTAssertFalse(p.ingest(type: type, timestamp: ts, location: .zero, flags: flags, keyCode: keyCode,
                                        source: src == .tap ? .local : .tap))
            }
            expected.append((kind, held))
            fed += 1
        }

        for cycle in 0..<300 {
            send(.leftMouseDown, .down, shift: false, duplicate: true)
            for i in 0..<10 { send(.leftMouseDragged, .dragged, shift: false, duplicate: i % 3 == 0) }
            send(.flagsChanged, .flags, shift: true)
            if cycle % 7 == 0 {
                // macOS disabled the tap mid-drag; it must come straight back and keep delivering.
                p.ingest(type: cycle % 2 == 0 ? .tapDisabledByTimeout : .tapDisabledByUserInput,
                         timestamp: 0, location: nil, flags: 0, source: .tap)
                expectedReenables += 1
                XCTAssertEqual(reenables, expectedReenables)
            }
            for i in 0..<10 { send(.leftMouseDragged, .dragged, shift: true, duplicate: i % 4 == 0) }
            if cycle % 11 == 0 { send(.keyDown, .escape, shift: true, keyCode: 53) }
            send(.leftMouseUp, .up, shift: true, duplicate: true)
            send(.flagsChanged, .flags, shift: false)
            // Non-Escape keys are ignored and do not disturb the stream.
            ts += 1
            XCTAssertFalse(p.ingest(type: .keyDown, timestamp: ts, location: nil, flags: 0, keyCode: 12, source: .tap))
        }

        XCTAssertGreaterThanOrEqual(fed, 5_000)
        XCTAssertEqual(reenables, expectedReenables)
        XCTAssertEqual(got.count, expected.count)
        XCTAssertTrue(zip(got, expected).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 })
        XCTAssertEqual(got.last?.0, .flags)
        XCTAssertEqual(got.last?.1, false) // last modifier state: Shift released

        // After the final re-enable, a fresh drag is still delivered with live modifiers.
        p.ingest(type: .tapDisabledByUserInput, timestamp: 0, location: nil, flags: 0, source: .tap)
        XCTAssertEqual(reenables, expectedReenables + 1)
        ts += 7
        XCTAssertTrue(p.ingest(type: .leftMouseDown, timestamp: ts, location: .zero, flags: shift, source: .tap))
        XCTAssertEqual(got.last?.0, .down)
        XCTAssertEqual(got.last?.1, true)
    }
}
