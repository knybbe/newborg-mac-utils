import XCTest
@testable import DisplaysModule

@MainActor
final class DisplaysEngineTests: XCTestCase {
    let builtin = Endpoint(displayId: 1, identity: EndpointIdentity(uuid: "B", vendorId: 0x610, productId: 1, serial: 0),
                           name: "Built-in", isBuiltin: true, bounds: CGRect(x: 0, y: 0, width: 1512, height: 982))
    let upperId = EndpointIdentity(uuid: "U", vendorId: 0x6B3, productId: 0x1234, serial: 11)
    let lowerId = EndpointIdentity(uuid: "L", vendorId: 0x6B3, productId: 0x1234, serial: 22)
    var upper: Endpoint { Endpoint(displayId: 7, identity: upperId, name: "Duo upper", isBuiltin: false, bounds: CGRect(x: 1512, y: 0, width: 1920, height: 1200)) }
    var lower: Endpoint { Endpoint(displayId: 8, identity: lowerId, name: "Duo lower", isBuiltin: false, bounds: CGRect(x: 3432, y: 0, width: 1920, height: 1200)) }
    var enrollment: DuoEnrollment { DuoEnrollment(upper: upperId, lower: lowerId) }

    func testResolveBoth() {
        XCTAssertEqual(DuoConnection.resolve([builtin, lower, upper], enrollment: enrollment), .both(upper: upper, lower: lower))
    }

    func testResolveRequiresEnrollment() {
        XCTAssertEqual(DuoConnection.resolve([builtin, upper], enrollment: nil), .notEnrolled)
    }

    func testCollidingIdentitiesAreAmbiguous() {
        var twin = lower
        twin.identity = upperId
        XCTAssertEqual(DuoConnection.resolve([builtin, upper, twin], enrollment: enrollment), .ambiguous)
        XCTAssertEqual(DuoConnection.resolve([builtin], enrollment: DuoEnrollment(upper: upperId, lower: upperId)), .ambiguous)
    }

    func testChangedDisplayIdsStillMatchByIdentity() {
        var u = upper; u.displayId = 99
        XCTAssertEqual(DuoConnection.resolve([builtin, u], enrollment: enrollment), .upperOnly(upper: u))
    }

    func testLeftStacksUpperAboveLowerFlushLeft() throws {
        let p = try ArrangementPlanner.plan(.left, builtin: builtin, connection: .both(upper: upper, lower: lower))
        XCTAssertEqual(p.origins[8], CGPoint(x: -1920, y: 982 - 1200))
        XCTAssertEqual(p.origins[7], CGPoint(x: -1920, y: 982 - 2400))
        XCTAssertNil(p.origins[1])
        XCTAssertEqual(p.mirrors[7], .some(nil))
        XCTAssertEqual(p.mirrors[8], .some(nil))
    }

    func testRightStacksAtBuiltinMaxX() throws {
        let p = try ArrangementPlanner.plan(.right, builtin: builtin, connection: .both(upper: upper, lower: lower))
        XCTAssertEqual(p.origins[8], CGPoint(x: 1512, y: -218))
        XCTAssertEqual(p.origins[7], CGPoint(x: 1512, y: -1418))
    }

    func testTentMirrorsLowerToUpperAndNeverTheBuiltin() throws {
        let p = try ArrangementPlanner.plan(.tent, builtin: builtin, connection: .both(upper: upper, lower: lower))
        XCTAssertEqual(p.mirrors[8], .some(7))
        XCTAssertEqual(p.mirrors[7], .some(nil))
        XCTAssertFalse(p.mirrors.keys.contains(1))
        XCTAssertEqual(p.origins[7], CGPoint(x: 1512, y: 0))
    }

    func testTentNeedsBoth() {
        XCTAssertThrowsError(try ArrangementPlanner.plan(.tent, builtin: builtin, connection: .upperOnly(upper: upper))) {
            XCTAssertEqual($0 as? PlanError, .needsBothScreens)
        }
    }

    func testTopStripCentresUpperAndAwaitsLowerDisconnect() throws {
        let p = try ArrangementPlanner.plan(.topStrip, builtin: builtin, connection: .both(upper: upper, lower: lower), topStripOffset: 10)
        XCTAssertEqual(p.origins[7], CGPoint(x: -204 + 10, y: -1200))
        XCTAssertEqual(p.awaitingDisconnect, [8])
        let solo = try ArrangementPlanner.plan(.topStrip, builtin: builtin, connection: .upperOnly(upper: upper))
        XCTAssertTrue(solo.awaitingDisconnect.isEmpty)
    }

    func testMissingBuiltinThrows() {
        XCTAssertThrowsError(try ArrangementPlanner.plan(.left, builtin: nil, connection: .both(upper: upper, lower: lower))) {
            XCTAssertEqual($0 as? PlanError, .noBuiltin)
        }
    }

    func testCombinationKeyIsOrderIndependent() {
        XCTAssertEqual(CombinationKey(endpoints: [builtin, upper, lower]), CombinationKey(endpoints: [lower, builtin, upper]))
        XCTAssertNotEqual(CombinationKey(endpoints: [builtin, upper]), CombinationKey(endpoints: [upper]))
    }

    func testSettler() {
        var s = TopologySettler()
        XCTAssertNil(s.fireTime())
        s.note(eventAt: 10)
        XCTAssertEqual(s.fireTime(), 10.75)
        s.note(eventAt: 10.5)
        XCTAssertEqual(s.fireTime(), 11.25)
        for t in stride(from: 11.0, through: 14.0, by: 0.5) { s.note(eventAt: t) }
        XCTAssertEqual(s.fireTime(), 13.0) // capped at first + 3 s
    }

    final class FakeBackend: DisplayConfigBackend {
        var log: [String] = []
        var failOn: String?
        var state = DisplaySnapshot()
        var pending = DisplaySnapshot()
        func begin() throws { log.append("begin"); pending = state }
        func setMirror(_ d: CGDirectDisplayID, of m: CGDirectDisplayID?) throws {
            log.append("mirror \(d)->\(m.map(String.init) ?? "none")")
            if failOn == "mirror" { throw DisplayBackendError(step: "mirror", code: -1) }
            pending.mirrors[d] = m
        }
        func setOrigin(_ d: CGDirectDisplayID, to o: CGPoint) throws {
            log.append("origin \(d)")
            if failOn == "origin" { throw DisplayBackendError(step: "origin", code: -2) }
            pending.origins[d] = o
        }
        func complete() throws { log.append("complete"); state = pending }
        func cancel() { log.append("cancel") }
        func snapshot() -> DisplaySnapshot { state }
    }

    func testApplyCommitsAndReadsBack() throws {
        let b = FakeBackend()
        let p = try ArrangementPlanner.plan(.right, builtin: builtin, connection: .both(upper: upper, lower: lower))
        try DisplayArranger.apply(p, backend: b)
        XCTAssertEqual(b.log.first, "begin")
        XCTAssertEqual(b.log.last, "complete")
        XCTAssertEqual(DisplayArranger.mismatches(p, actual: b.snapshot()), [])
    }

    func testStagingErrorCancelsAndChangesNothing() throws {
        let b = FakeBackend()
        b.state = DisplaySnapshot(origins: [7: CGPoint(x: 5, y: 5)])
        b.failOn = "origin"
        let p = try ArrangementPlanner.plan(.right, builtin: builtin, connection: .both(upper: upper, lower: lower))
        XCTAssertThrowsError(try DisplayArranger.apply(p, backend: b))
        XCTAssertEqual(b.log.last, "cancel")
        XCTAssertEqual(b.state.origins[7], CGPoint(x: 5, y: 5))
    }

    func testRevertPlanRestoresSnapshot() throws {
        let b = FakeBackend()
        let before = DisplaySnapshot(origins: [7: CGPoint(x: 1512, y: 0), 8: CGPoint(x: 3432, y: 0)])
        b.state = before
        try DisplayArranger.apply(try ArrangementPlanner.plan(.tent, builtin: builtin, connection: .both(upper: upper, lower: lower)), backend: b)
        XCTAssertEqual(b.state.mirrors[8], 7)
        try DisplayArranger.apply(DisplayArranger.revertPlan(to: before, arrangement: .right), backend: b)
        XCTAssertNil(b.state.mirrors[8] ?? nil)
        XCTAssertEqual(b.state.origins[8], CGPoint(x: 3432, y: 0))
    }
}
