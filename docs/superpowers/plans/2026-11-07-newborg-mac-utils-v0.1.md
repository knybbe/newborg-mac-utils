# Newborg Mac Utils v0.1 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship v0.1 of one Swift menu bar app that combines Screenshot (from MacScreenshot), a clean-room Window Menu, Snap (absolute-pixel zones) and Displays (Zenbook Duo arrangements), with pure engines covered by unit tests.

**Architecture:** A SwiftPM package with one executable (`NewborgMacUtils`), a shared `NewborgCore` library and four feature libraries. Every piece of policy (geometry, selection, equalisation, validation, identity, arrangement planning, debounce, semver) is a pure value-type engine with XCTest coverage; AppKit/AX/CG adapters are thin and are verified by building and by manual checks on Kim's Mac. Spec: `docs/superpowers/specs/2026-11-06-newborg-mac-utils-design.md`.

**Tech Stack:** Swift 5.9 language mode (tools 5.9, built with Xcode 27 / Swift 6.4), AppKit, SwiftUI, ApplicationServices (AX), CoreGraphics display services, ScreenCaptureKit (macOS 14+) with a CG fallback on 13, Carbon `RegisterEventHotKey`, IOKit (read-only diagnostics), XCTest. No third-party packages.

## Global Constraints

- macOS 13+ deployment target; Apple Silicon first.
- Bundle ID `fi.iki.kny.NewborgMacUtils`; `LSUIElement` = true; app name "Newborg Mac Utils".
- Licence MIT. Allowed dependency licences: MIT, BSD, Apache, zlib, PSF-2.0, IJG. No GPL/LGPL/AGPL/MPL/OFL. v0.1 has zero dependencies.
- Window Menu is a clean-room rewrite: no code from `MacWinMenu`. MacScreenshot code may be reused with its MIT notice (`THIRD_PARTY_NOTICES.md`).
- Snap layouts are integer rectangles in display-mode pixels, top-left origin. Never proportions. Copy only between copy-compatible displays (same pixel canvas, logical size, rotation). No scaling or clipping.
- Public APIs only: no private CGS, no TCC resets, no quarantine stripping, no root.
- No polling timers at idle; no telemetry; manual update checks only; manifest URL `https://knybbe.github.io/newborg-labs/apple/newborg-mac-utils/version.json`.
- Files under `~/Library/Application Support/Newborg Mac Utils/`, atomic writes with `.bak` last-known-good.
- System fonts only; consumer look (SF Symbols, rounded cards, system materials).
- CI: self-hosted `kny-mac` only; price-guard aware.
- Commits as Kim Nyberg <kny@iki.fi> via one-shot env vars.

---

## File structure

```
Package.swift
THIRD_PARTY_NOTICES.md                                  MacScreenshot MIT notice
Sources/NewborgCore/
  Geometry/PixelGeometry.swift             PixelRect, PixelPoint, DisplayGeometry (pixel<->global logical)
  Displays/DisplayIdentity.swift           DisplayLayoutKey, DisplayDescriptor, copy compatibility
  Displays/DisplayInventory.swift          CG enumeration -> [DisplayDescriptor], NSScreen mapping
  Storage/JSONFileStore.swift              atomic Codable store with last-known-good
  Settings/AppSettings.swift               settings.json model + SettingsStore (ObservableObject)
  Windows/WindowSnapshot.swift             immutable snapshot + AXWindow handle
  Windows/AXWindow.swift                   AX attribute helpers, frame read/write with readback
  Windows/WindowTracker.swift              focused window via AXObserver + NSWorkspace (no poller)
  Permissions/Permissions.swift            AX / Screen Recording status + prompts + Settings links
  Input/HotKey.swift                       Carbon hotkey registration
  Input/PointerMonitor.swift               shared global mouse/modifier monitor (ref-counted)
  Update/Updater.swift                     SemVer, UpdateManifest validation, manual check
  Module/AppModule.swift                   module protocol + registry
Sources/ScreenshotModule/                  AspectRatio, ResizeMode, WindowSizePreset, WindowFrameCalculator (reused),
                                           ScreenshotResizer (AX), CaptureService (SCK + CG + CLI), views
Sources/WindowMenuModule/                  MenuModel, ShortcutFormatter, StripPlacement (pure), MenuBarReader (AX),
                                           TitleBarStripController (NSPanel), WindowMenuModule
Sources/SnapModule/
  Model/ZoneLayout.swift                   Zone, ZoneLayout, LayoutDocument (schema v1), validation, limits
  Engine/ZoneSelection.swift               hover band, hysteresis, rectangular union
  Engine/LayoutEditing.swift               moveEdge (linked), split, merge, equalize, setRect, delete
  Engine/EdgeSnapping.swift                snap to candidate edges
  Library/LayoutLibrary.swift              per-key layouts, assignments, copy, persistence, templates
  Drag/SnapDragController.swift            modifier-drag session, preview overlay, commit
  Editor/LayoutEditorController.swift      full-screen overlay window, view, toolbar
Sources/DisplaysModule/
  Model/DuoModel.swift                     Arrangement, DuoEnrollment, DuoProfile, CombinationKey
  Engine/ArrangementPlanner.swift          pure plan for left/right/tent/topStrip
  Engine/TopologySettler.swift             750 ms quiet / 3 s cap debounce (pure)
  Backend/DisplayBackend.swift             transaction protocol + CG implementation + snapshot/readback
  Backend/IORegistryProbe.swift            read-only transport diagnostics
  DisplaysModule.swift                     reconfiguration callback, apply/keep/revert, picker
Sources/NewborgMacUtils/                   main, AppDelegate, StatusItem popover, Settings window, onboarding
Tests/...Tests/                            one test target per library
scripts/build-app.sh                       release build -> .app (+ optional DMG); local ad-hoc sign only
.github/workflows/ci.yml                   self-hosted kny-mac, price-guard check, swift test + app build
```

## Task 1: Package scaffold, Core geometry and identity

**Files:** `Package.swift`, `Sources/NewborgCore/Geometry/PixelGeometry.swift`, `Sources/NewborgCore/Displays/DisplayIdentity.swift`, `Tests/NewborgCoreTests/PixelGeometryTests.swift`, `Tests/NewborgCoreTests/DisplayIdentityTests.swift`

**Produces:**
- `struct PixelRect: Codable, Hashable { var x, y, width, height: Int; minX, maxX, minY, maxY, area; func intersects(_:) -> Bool; func contains(_ p: PixelPoint) -> Bool; func union(_:) -> PixelRect; func contains(_ r: PixelRect) -> Bool }`
- `struct PixelPoint: Hashable { var x, y: Int }`
- `struct DisplayGeometry { pixelWidth, pixelHeight: Int; logicalFrame: CGRect /* global, top-left */; usableLogicalFrame: CGRect; func globalRect(for: PixelRect) -> CGRect; func pixelPoint(for: CGPoint) -> PixelPoint; func pixelRect(for: CGRect) -> PixelRect; var usablePixelRect: PixelRect; func pixels(forPoints: CGFloat, axis: Axis) -> Int }`
- `struct DisplayLayoutKey: Codable, Hashable { vendorId, productId: UInt32; pixelWidth, pixelHeight, logicalWidth, logicalHeight, rotationDegrees: Int; func isCopyCompatible(with:) -> Bool; var sizeLabel: String }`

- [ ] Write failing tests:
  - `globalRect` on a 2x Retina display at origin (-1512, -982) maps pixel rect (0,0,1512,982) to logical (-1512,-982,756,491).
  - Shared edges stay shared: converting (0,0,1001,10) and (1001,0,999,10) on a 3024 px / 1512 pt display gives touching CGRects (first.maxX == second.minX).
  - Non-Retina 1:1 and scaled 3840 px / 2560 pt (1.5) conversions round edges, not sizes.
  - `pixelPoint` inverts `globalRect` within one pixel.
  - Keys: same vendor/product/mode equal regardless of serial; different logical size => not copy compatible; different vendor but same canvas => copy compatible.
- [ ] Run `swift test --filter NewborgCoreTests` — expect compile failure.
- [ ] Implement: edge rounding `round(origin + edge * scale)` per edge.
- [ ] Run tests — expect PASS. Commit `feat(core): pixel geometry and display layout keys`.

## Task 2: Snap model, validation and document I/O

**Files:** `Sources/SnapModule/Model/ZoneLayout.swift`, `Tests/SnapModuleTests/ZoneLayoutTests.swift`

**Produces:** `struct Zone: Codable, Hashable { var id: String; var rect: PixelRect }`, `struct ZoneLayout: Codable, Identifiable { id: UUID; name: String; displayKey: DisplayLayoutKey; usableRect: PixelRect; zones: [Zone] }`, `enum LayoutValidationError: Error, Equatable { emptyName, nonPositive(zone), outOfBounds(zone), overlap(a, b), duplicateId(id), tooManyZones, tooSmall(zone) }`, `ZoneLayout.validate(minZoneSize: Int) throws`, `struct LayoutDocument: Codable { schemaVersion: Int; coordinateSpace: String; layouts; assignments: [LayoutAssignment] }`, `LayoutDocument.decode(_ data: Data) throws -> LayoutDocument` (5 MB / 100 layouts / 256 zones, schema 1 only, non-integral numbers rejected), `encode() -> Data`.

- [ ] Tests: the spec §5 example decodes, validates and round-trips; `1.5` coordinates fail; schemaVersion 2 fails with `.unsupportedSchema(2)`; overlapping zones fail with `.overlap("a","b")`; >256 zones fail; 6 MB payload fails before parsing.
- [ ] Implement, test, commit `feat(snap): v1 layout model, validation and exchange format`.

## Task 3: Zone selection and rectangular union

**Files:** `Sources/SnapModule/Engine/ZoneSelection.swift`, `Tests/SnapModuleTests/ZoneSelectionTests.swift`

**Produces:** `struct ZoneSelector { band: Int; hysteresis: Int; mutating func select(at: PixelPoint, in: [Zone]) -> ZoneSelection? }`, `struct ZoneSelection: Equatable { zoneIds: [String] /* sorted */; rect: PixelRect }`, `static func rectangularUnion(_ zones: [Zone]) -> PixelRect?`.

- [ ] Tests (2x2 grid of 100 px zones, band 12, hysteresis 3): interior point picks one zone; point on vertical boundary picks both; point at centre junction picks all four; L-shaped 3-zone candidate (columns of unequal splits) reduces to hovered zone; point in a gap picks nearest zone; leaving the band by < 3 px keeps the previous selection; tie order is by zone id.
- [ ] Implement, test, commit `feat(snap): boundary-band zone selection with rectangular unions`.

## Task 4: Layout editing engine

**Files:** `Sources/SnapModule/Engine/LayoutEditing.swift`, `Sources/SnapModule/Engine/EdgeSnapping.swift`, `Tests/SnapModuleTests/LayoutEditingTests.swift`

**Produces:** `enum ZoneEdge { left, right, top, bottom }`, `enum LayoutEditError: Error, Equatable { notRectangular, notAGrid, linkedNeighborConflict, tooSmall, outOfBounds, overlap }`, `struct LayoutEditor { minSize: Int; func moveEdge(_ edge: ZoneEdge, of id: String, to: Int, in: ZoneLayout) throws -> ZoneLayout; func split(_ id: String, vertically: Bool, in:) throws -> ZoneLayout; func merge(_ ids: [String], in:) throws -> ZoneLayout; func equalizeWidths(_ ids: [String], in:) throws -> ZoneLayout; func equalizeHeights(...); func setRect(_ rect: PixelRect, for id: String, in:) throws -> ZoneLayout; func delete(_ ids:, in:) -> ZoneLayout }`, `struct EdgeSnapper { threshold: Int; func snap(_ value: Int, to candidates: [Int]) -> Int }`, `ZoneLayout.templates(usable:)` (full, two columns, three columns, 2x2 grid).

- [ ] Tests: moving the shared divider of two columns moves both zones (no crack); moving an outer edge past the usable rect throws `.outOfBounds`; equalize three columns of widths 1000/1500/1340 in span 3840 yields 1280/1280/1280; span 1001 over 3 yields 334/334/333 (left-to-right remainder); equalize a 2x2 grid's widths also moves linked zones in the other row; equalize when a neighbour would shrink below min throws `.linkedNeighborConflict`; merging L-shape throws `.notRectangular`; splitting 1001 wide gives 501 + 500; snapper picks the nearest candidate within threshold and leaves others.
- [ ] Implement, test, commit `feat(snap): linked-edge editing, split/merge and equal sizing`.

## Task 5: Layout library and persistence

**Files:** `Sources/NewborgCore/Storage/JSONFileStore.swift`, `Sources/SnapModule/Library/LayoutLibrary.swift`, tests.

**Produces:** `final class JSONFileStore<T: Codable> { init(url: URL); func load() throws -> T?; func save(_: T) throws; func loadLastKnownGood() throws -> T? }`; `struct LayoutLibrary { var document: LayoutDocument; func activeLayout(for key:) -> ZoneLayout?; mutating func upsert(_:); mutating func assign(_ layoutId:, to key:); func copyTargets(for layout:, among keys:) -> [DisplayLayoutKey]; mutating func copy(_ layoutId:, to key:) throws -> ZoneLayout }`.

- [ ] Tests: save then load round-trips; corrupt live file -> load throws and `.bak` still has last good; copy to an incompatible key throws `.incompatibleDisplay` and does not mutate; copy clones exact rects with a new UUID.
- [ ] Implement, test, commit.

## Task 6: Displays engines (planner, combination key, settler, fake transaction)

**Files:** `Sources/DisplaysModule/Model/DuoModel.swift`, `Engine/ArrangementPlanner.swift`, `Engine/TopologySettler.swift`, `Backend/DisplayBackend.swift`, tests.

**Produces:** `enum Arrangement: String, Codable, CaseIterable { left, right, tent, topStrip }`; `struct Endpoint { instanceId: String; vendorId, productId, serial: UInt32; isBuiltin: Bool; logicalSize: CGSize; pixelSize; displayId: CGDirectDisplayID }`; `struct DuoEnrollment: Codable { upper: EndpointIdentity; lower: EndpointIdentity }`; `struct DisplayPlan: Equatable { origins: [CGDirectDisplayID: CGPoint]; mirrors: [CGDirectDisplayID: CGDirectDisplayID] /* slave->master */; unmirror: [CGDirectDisplayID]; awaitingDisconnect: [CGDirectDisplayID]; notes: [String] }`; `ArrangementPlanner.plan(_:builtin:upper:lower:topStripOffset:) throws -> DisplayPlan`; `TopologySettler(quiet: 0.75, cap: 3.0)` with `mutating func note(eventAt:)` and `func fireDate() -> TimeInterval?`; `protocol DisplayTransactionBackend { func begin() throws -> Token; configureOrigin; configureMirror; complete; cancel; currentState() -> DisplayState }`; `DisplayArranger.apply(_ plan:, backend:) throws` (cancels on any staging error).

- [ ] Tests: Left puts upper above lower flush to builtin's left edge, lower bottom-aligned with builtin; Right mirrors that to builtin.maxX; Tent mirrors lower->upper and places upper right of builtin, builtin never mirrored; Top strip centres upper above builtin with offset and lists lower as awaiting disconnect; missing builtin throws; settler fires 750 ms after last event but never later than 3 s after first; arranger calls cancel and rethrows when the fake backend fails mid-transaction; combination key is order-independent.
- [ ] Implement, test, commit.

## Task 7: Core runtime services (AX window, tracker, permissions, hotkey, pointer monitor, settings, updater)

**Files:** `Sources/NewborgCore/Windows/*`, `Permissions/*`, `Input/*`, `Settings/AppSettings.swift`, `Update/Updater.swift`, `Module/AppModule.swift`, `Tests/NewborgCoreTests/UpdaterTests.swift`.

**Produces:** `protocol AppModule: AnyObject { var id: String; var displayName: String; func start(); func stop(); var isRunning: Bool }`; `final class WindowTracker: ObservableObject { @Published var focused: WindowSnapshot?; func retain(); func release() }` (AXObserver for focused-window/moved/resized, workspace activation; no timer); `AXWindow.frame`, `AXWindow.setFrame(_:) -> CGRect /* readback */`, `AXWindow.at(point:)`, `zoomButtonFrame`; `Permissions.isAccessibilityTrusted`, `requestAccessibility()`, `hasScreenRecording`, `requestScreenRecording()`, `openSettings(_:)`; `HotKey(keyCode:modifiers:handler:)`; `PointerMonitor.shared.subscribe(_:) -> token`; `SemVer(string)` strict, `UpdateManifest.validate()` (schemaVersion 1, https dmgURL, 64-hex sha256), `Updater.check() async -> UpdateCheckResult`.

- [ ] Tests (pure parts): `SemVer("1.2.3") < SemVer("1.10.0")`; `"v1.2"`, `"1.2.3-"`, `"01.2.3"` rejected; prerelease ordering `1.0.0-beta < 1.0.0`; manifest with http URL or 63-char hash rejected.
- [ ] Implement adapters; `swift build` must be warning-free in our code. Commit.

## Task 8: Screenshot module (reuse MacScreenshot)

Move `AspectRatio`, `DimensionPreservation`, `WindowSizePreset`, `WindowFrameCalculator` and their tests verbatim (MIT notice in `THIRD_PARTY_NOTICES.md`). New `ScreenshotResizer` uses `WindowTracker`'s snapshot + `AXWindow.setFrame` and labels sizes as "points". New `CaptureService`: ScreenCaptureKit `SCScreenshotManager` on macOS 14+, `CGWindowListCreateImage` on 13 (loaded only via `#available`), async time-bounded `screencapture -c -o -l<id>` fallback; image data prepared before touching the pasteboard; frame capture only after confirmation. Views: target window card, ratio grid, exact presets, capture button.

- [ ] Migrated tests pass unchanged. Commit `feat(screenshot): port MacScreenshot resize and capture`.

## Task 9: Window Menu module (clean-room)

Pure: `MenuItemModel` tree, `ShortcutFormatter.keyEquivalent(cmdChar:modifiers:) -> (String, NSEvent.ModifierFlags)` (AX modifier bits: 1 shift, 2 option, 4 control, 8 no-command), `StripPlacement.frame(windowFrame:zoomButtonMaxX:screenFrame:) -> CGRect` (AppKit coordinates, 6 pt gap after traffic lights, clamped to screen). Adapters: `MenuBarReader` (lazy AXMenuBar children; builds NSMenu on demand; AXPress only if owner pid is still frontmost), `TitleBarStripController` (non-activating borderless NSPanel; collapsed pill shows a menu glyph; ⌃⌥M or click expands to titles; clicking a title pops the native NSMenu below it; outside click/action collapses; hides during drags, Space change, sleep, and when no focused window).

- [ ] Tests for formatter and placement. Commit.

## Task 10: Snap runtime (drag + overlay editor)

`SnapDragController`: subscribes to `PointerMonitor`; on left mouse-down records `AXWindow.at(point)` and its frame; on drag throttles AX reads to ≤ 30 Hz and confirms a move when origin changes and size does not; when the modifier (default Shift) is held, shows `SnapOverlayWindow` (click-through, per display) with all zones and highlighted selection; mouse-up with modifier commits `AXWindow.setFrame` once and reports readback differences; Escape/modifier-release cancels. `LayoutEditorController`: borderless window covering the chosen screen at `.statusBar` level; translucent dim; zones drawn with name and px size; click / ⌘-click select; drag edges (linked) with snapping to zone edges and underlying window edges (CGWindowList bounds snapshot taken once at open), Option bypasses magnetism; toolbar (templates, Split ⟷/↕, Merge, Equal Width, Equal Height, Delete, Undo, Redo, Cancel, Save); numeric inspector; arrows nudge selected zone's last-touched edge by 1 px (Shift 10 px); Esc cancels, Return saves.

- [ ] Build; manual verification list in `docs/testing/manual-checklist.md`. Commit.

## Task 11: Displays runtime

`DisplayInventory` from `CGGetOnlineDisplayList` + `CGDisplayCopyDisplayMode` + `CGDisplayCreateUUIDFromDisplayID`; reconfiguration callback -> `TopologySettler`; enrollment UI (Identify flashes a large label on each external screen; user assigns Upper/Lower); arrangement picker in the menu and Settings; `CGDisplayBackend` with begin/origin/mirror/complete(.forSession)/cancel; 15 s Keep/Revert confirmation for manual applies; Top strip shows disconnect instruction; `IORegistryProbe` read-only diagnostics export.

- [ ] Build, run unit tests. Commit.

## Task 12: App shell, settings, onboarding, packaging, CI

`main.swift` + `AppDelegate` (accessory policy, NSStatusItem + NSPopover), `ModuleRegistry` honours `settings.json` enablement, SwiftUI `SettingsView` (General, Screenshot, Window Menu, Snap, Displays, About & Updates), onboarding window for Accessibility/Screen Recording, `Resources/Info.plist`, `scripts/build-app.sh` (release build, bundle, ad-hoc local signature labelled as dev-only, optional `--dmg`), `.github/workflows/ci.yml` (`runs-on: [self-hosted, macOS, ARM64, kny-mac]`, price-guard gate, `swift test`, `scripts/build-app.sh`).

- [ ] `swift test` green; `scripts/build-app.sh` produces `build/Newborg Mac Utils.app`; app launches and quits cleanly from the build folder without being installed. Commit and push.

## Self-review

- Spec coverage: §4 geometry/identity -> T1; §5 data -> T2, T5; §6 -> T8; §7 -> T9; §8 -> T3, T4, T10; §9 -> T6, T11; §10 permissions -> T7, T12; §11 perf (no pollers) -> T7, T10; §12 packaging -> T12. Deferred beyond v0.1 and tracked in the README roadmap: Developer ID signing/notarization, performance baseline measurements, Labs site, hardware port fingerprint repeatability study, settings migration import from the old apps.
- Names are consistent across tasks (`PixelRect`, `ZoneLayout`, `LayoutEditor`, `ZoneSelector`, `DisplayPlan`, `AXWindow`).
