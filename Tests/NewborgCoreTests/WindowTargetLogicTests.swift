import XCTest
@testable import NewborgCore

@MainActor
final class WindowTargetLogicTests: XCTestCase {
    private let edgeInbox = CGRect(x: 1520, y: 1050, width: 1520, height: 1020)
    private let edgeDocs  = CGRect(x: 0, y: 1050, width: 1520, height: 1019)
    private let edgeMeet  = CGRect(x: 1015, y: 30, width: 1288, height: 1020)
    private let textEdit  = CGRect(x: 506, y: 158, width: 661, height: 431)

    private func axWindow(title: String, frame: CGRect, role: String = "AXWindow") -> AXWindowFacts {
        AXWindowFacts(role: role, subrole: "AXStandardWindow", title: title, frame: frame)
    }

    private func cg(_ id: UInt32, frame: CGRect, title: String, z: Int, layer: Int = 0, alpha: Double = 1) -> CGWindowFacts {
        CGWindowFacts(id: id, layer: layer, alpha: alpha, title: title, frame: frame, zOrder: z)
    }

    func testUsableWindowRejectsApplicationElementAndTinyOrMinimized() {
        XCTAssertFalse(AXWindowFacts(role: "AXApplication", title: "TextEdit", frame: nil).isUsableWindow)
        XCTAssertFalse(AXWindowFacts(role: "AXWindow", title: "x", frame: CGRect(x: 0, y: 0, width: 40, height: 200)).isUsableWindow)
        XCTAssertFalse(AXWindowFacts(role: "AXWindow", title: "x", frame: textEdit, isMinimized: true).isUsableWindow)
        XCTAssertTrue(axWindow(title: "Doc", frame: textEdit).isUsableWindow)
        XCTAssertTrue(axWindow(title: "Full", frame: edgeInbox, role: "AXWindow").isUsableWindow)
        var full = axWindow(title: "Full", frame: edgeInbox)
        full.isFullScreen = true
        XCTAssertTrue(full.isUsableWindow, "Fullscreen windows must still be a Screenshot target")
    }

    func testLegacyPickRejectsApplicationElementWithNoFrame() {
        let app = AXWindowFacts(role: "AXApplication", title: "TextEdit", frame: nil)
        XCTAssertNil(WindowTargetLogic.legacyPick(focused: app, main: app, cgWindows: [
            cg(1, frame: textEdit, title: "nmu-019-resize-test.txt", z: 0)
        ]))
    }

    func testLegacyPickDropsNonNormalLevelUniqueMatch() {
        let focused = axWindow(title: "Palette", frame: CGRect(x: 10, y: 10, width: 400, height: 300))
        let cgWin = cg(7, frame: focused.frame!, title: "Palette", z: 0, layer: 3)
        XCTAssertNil(WindowTargetLogic.legacyPick(focused: focused, main: nil, cgWindows: [cgWin]))
    }

    func testPickPrefersValidFocusedWindow() {
        let focused = axWindow(title: "Inbox - user@example.com", frame: edgeInbox)
        let other = axWindow(title: "Google Meet", frame: edgeMeet)
        let cgs = [
            cg(11, frame: edgeInbox, title: "Inbox - user@example.com - Example Mail", z: 0),
            cg(12, frame: edgeMeet, title: "Google Meet", z: 1)
        ]
        let pick = WindowTargetLogic.pick(focused: focused, main: other, axWindows: [focused, other], cgWindows: cgs)
        XCTAssertEqual(pick?.source, .axFocused)
        XCTAssertEqual(pick?.cgWindowID, 11)
        XCTAssertEqual(pick?.usedAX, true)
    }

    func testPickFallsBackToMainWhenFocusedIsTheApplication() {
        let bogus = AXWindowFacts(role: "AXApplication", title: "Edge", frame: nil)
        let main = axWindow(title: "Google Meet", frame: edgeMeet)
        let cgs = [
            cg(11, frame: edgeInbox, title: "Inbox", z: 0),
            cg(12, frame: edgeMeet, title: "Google Meet", z: 1)
        ]
        let pick = WindowTargetLogic.pick(focused: bogus, main: main, axWindows: [main], cgWindows: cgs)
        XCTAssertEqual(pick?.source, .axMain)
        XCTAssertEqual(pick?.cgWindowID, 12)
    }

    func testPickMatchesAXWindowToFrontCGWhenFocusedMissing() {
        let inbox = axWindow(title: "", frame: edgeInbox)
        let docs = axWindow(title: "Changelog", frame: edgeDocs)
        let cgs = [
            cg(21, frame: edgeInbox, title: "Inbox - user@example.com - Example Mail", z: 0),
            cg(22, frame: edgeDocs, title: "Changelog | Google Antigravity Docs", z: 1)
        ]
        let pick = WindowTargetLogic.pick(focused: nil, main: nil, axWindows: [docs, inbox], cgWindows: cgs)
        XCTAssertEqual(pick?.source, .axWindowMatchingFrontCG)
        XCTAssertEqual(pick?.cgWindowID, 21)
        XCTAssertEqual(pick?.title, "Inbox - user@example.com - Example Mail",
                       "Empty AX titles should take the CG window title")
    }

    func testPickUsesTheOnlyAXWindowWhenItDoesNotMatchFrontCG() {
        // Other Space / slightly-off AX frame vs a different front CG window:
        // still use the only real AX window so resize has a target.
        let only = axWindow(title: "nmu-019-resize-test.txt", frame: textEdit)
        let other = CGRect(x: 10, y: 10, width: 800, height: 600)
        let pick = WindowTargetLogic.pick(focused: nil, main: nil, axWindows: [only],
                                          cgWindows: [cg(3, frame: other, title: "other", z: 0)])
        XCTAssertEqual(pick?.source, .axOnlyWindow)
        XCTAssertEqual(pick?.title, "nmu-019-resize-test.txt")
        XCTAssertNil(pick?.cgWindowID)
    }

    func testPickUsesTheOnlyAXWindowWhenThereIsNoCGWindow() {
        let only = axWindow(title: "nmu-019-resize-test.txt", frame: textEdit)
        let pick = WindowTargetLogic.pick(focused: nil, main: nil, axWindows: [only], cgWindows: [])
        XCTAssertEqual(pick?.source, .axOnlyWindow)
        XCTAssertEqual(pick?.frame, textEdit)
    }

    func testPickFallsBackToFrontCGWhenAXHasNoWindows() {
        // Chrome / Cursor / Electron: no AX windows, but a normal CG window is on screen.
        let cgs = [cg(42, frame: edgeMeet, title: "Cursor", z: 0)]
        let pick = WindowTargetLogic.pick(focused: nil, main: nil, axWindows: [], cgWindows: cgs)
        XCTAssertEqual(pick?.source, .cgFront)
        XCTAssertEqual(pick?.cgWindowID, 42)
        XCTAssertEqual(pick?.title, "Cursor")
        XCTAssertEqual(pick?.usedAX, false)
    }

    func testPickFrontCGPrefersLayerZeroOverElevated() {
        let cgs = [
            cg(1, frame: CGRect(x: 0, y: 0, width: 38, height: 30), title: "extra", z: 0, layer: 25),
            cg(2, frame: textEdit, title: "Doc", z: 1, layer: 0)
        ]
        // The tiny elevated extra is not a visible-normal candidate; the document is.
        let pick = WindowTargetLogic.pick(focused: nil, main: nil, axWindows: [], cgWindows: cgs)
        XCTAssertEqual(pick?.cgWindowID, 2)
    }

    func testPickFrontCGAllowsNonNormalLevelWhenThatIsTheOnlyWindow() {
        // Some apps (palette-style) only have a floating-level window.
        let frame = CGRect(x: 100, y: 100, width: 800, height: 600)
        let cgs = [cg(9, frame: frame, title: "Studio", z: 0, layer: 3)]
        let pick = WindowTargetLogic.pick(focused: nil, main: nil, axWindows: [], cgWindows: cgs)
        XCTAssertEqual(pick?.source, .cgFront)
        XCTAssertEqual(pick?.cgWindowID, 9)
    }

    func testLooseFrameToleranceStillMatches() {
        let axFrame = CGRect(x: 506, y: 160, width: 661, height: 429) // a couple of points off
        let ax = axWindow(title: "Doc", frame: axFrame)
        let cgs = [cg(3, frame: textEdit, title: "nmu-019-resize-test.txt", z: 0)]
        let pick = WindowTargetLogic.pick(focused: ax, main: nil, axWindows: [ax], cgWindows: cgs)
        XCTAssertEqual(pick?.cgWindowID, 3)
    }

    func testNoPickWhenThereAreNoWindows() {
        XCTAssertNil(WindowTargetLogic.pick(focused: nil, main: nil, axWindows: [], cgWindows: []))
        let hidden = cg(1, frame: textEdit, title: "Ghost", z: 0, alpha: 0)
        XCTAssertNil(WindowTargetLogic.pick(focused: nil, main: nil, axWindows: [], cgWindows: [hidden]))
    }

    func testFramesMatch() {
        XCTAssertTrue(WindowTargetLogic.framesMatch(textEdit, textEdit, tolerance: 0))
        XCTAssertTrue(WindowTargetLogic.framesMatch(textEdit, textEdit.offsetBy(dx: 5, dy: -5), tolerance: 5))
        XCTAssertFalse(WindowTargetLogic.framesMatch(textEdit, textEdit.offsetBy(dx: 6, dy: 0), tolerance: 5))
    }
}
