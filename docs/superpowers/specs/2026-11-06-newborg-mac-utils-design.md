# Newborg Mac Utils — design specification

Date: 2026-11-06 · Owner: Kim Nyberg <kny@iki.fi>

Status: **approved by Kim on 2026-11-07** ("Rewrite macwinmenu from scratch as mit. Host as you planned. Go build"). Implementation is authorized. Installation on Kim's Mac, permission grants, display changes on real hardware, public releases and Labs site publication still require Kim's explicit go-ahead at the time.

## 0. Resolved decisions (2026-11-07)

1. **Window Menu is a clean-room MIT rewrite.** The title-bar menu module (MacWinMenu functionality) is written from scratch under MIT. No source code, file structure or text from `MacWinMenu` is copied, translated or paraphrased into this repository. Only its README and observable behaviour (feature list, ⌃⌥M default, title-bar placement next to the traffic lights, AXMenuBar read + AXPress dispatch) are used as a requirements reference. The relicensing gate in §2 and §15.4 is therefore closed: there is nothing to relicense.
2. **MacScreenshot code may be reused.** `knybbe/MacScreenshot` is Kim's own MIT project; reused files keep its MIT notice (see `THIRD_PARTY_NOTICES.md`).
3. **Hosting as planned.** The signed DMG, its SHA-256 and the update manifest are published on the public Newborg Labs GitHub Pages site (`knybbe/newborg-labs`, private repository with public Pages) under `apple/newborg-mac-utils/`. Building that site is a separate later task (§13); v0.1 only fixes the manifest URL `https://knybbe.github.io/newborg-labs/apple/newborg-mac-utils/version.json`.
4. **Module naming.** The `TitleBarMenus` boundary in §3 is implemented as the `WindowMenu` module ("Window Menu" in the UI).


## 1. Product and scope

One polished, local-first macOS 13+ Swift menu bar application replaces MacScreenshot and MacWinMenu and adds Snap and Displays. The app is named **Newborg Mac Utils**, uses `LSUIElement`, has one menu bar icon and one settings/onboarding experience, and exposes four independently toggleable modules. There is no Dock icon during ordinary operation. Native AppKit panels and SwiftUI settings follow system appearance, Dynamic Type where applicable, keyboard navigation, VoiceOver, and Reduce Motion; they must look like a consumer utility rather than a diagnostic dashboard.

The private source repository is `knybbe/newborg-mac-utils`, licensed MIT. A separate later private repository, `knybbe/newborg-labs`, supplies a deliberately public GitHub Pages hub. The app runs under the logged-in user without a privileged helper, private frameworks, drivers, or a background cloud service. No telemetry, automatic update polling, iCloud sync, proportional snap layouts, or automatic rescaling between different-size screens is included.

Success means the existing screenshot and menu workflows survive the consolidation, Shift-drag zoning and editing are immediate and predictable, and the Duo's known arrangements restore safely without claiming knowledge the hardware cannot provide.

## 2. Source inspection and reuse boundaries

The following source snapshots were inspected remotely on 2026-11-06; these are provenance references, not dependencies to execute:

- [MacScreenshot](https://github.com/knybbe/MacScreenshot/tree/cf35b0016095c7d69cb7ca9f0d758d41de76cb55), main commit `cf35b0016095c7d69cb7ca9f0d758d41de76cb55`.
- [MacWinMenu](https://github.com/MacWinMenu/tree/477454abed0666d16f3961f64c26daf3762b1a3d), main commit `477454abed0666d16f3961f64c26daf3762b1a3d`.
- Spatial Labs `index.html` blob `37c9a1c483a402eb6c1e38d964858a48d21c0d16` and Trimble Labs `index.html` blob `868a3aa6c1e5a48129c9e5d418a6ce46843f98a6` for visual conventions.

### Existing code to preserve and extract

Only the MacScreenshot rows below describe code that is reused. The MacWinMenu rows are a **behaviour inventory only** for the clean-room rewrite (§0.1); no MacWinMenu code is imported.

| Existing location / observed behavior | New ownership |
| --- | --- |
| MacScreenshot `App/MacScreenshotApp.swift`, `App/AppState.swift`, menu and settings views | App composition root and Screenshot view model; only one app entry point survives. |
| `Models/AspectRatio.swift`, `ResizeMode.swift`, `WindowSizePreset.swift`; `Services/WindowFrameCalculator.swift` | Screenshot preset/resize domain; retain ratio preservation, exact-size presets and visible-screen accommodation. |
| `Models/TargetWindowInfo.swift`, `Services/WindowManager.swift` | Core window snapshot, target retention and AX frame mutation; Screenshot keeps resize policy. WindowManager remembers the last non-helper app when its popover opens. |
| `Services/ScreenshotService.swift`, `SoundFeedback.swift` | Screenshot capture/clipboard and feedback. Current capture uses `CGWindowListCreateImage`, window-ID `screencapture -c -o -l…` fallback and frame capture, with PNG/TIFF clipboard output. |
| `Services/PermissionsManager.swift`, `UpdateManager.swift` | Shared permissions and manual updater; preserve user-visible workflow, not unsafe implementation details. |
| MacWinMenu `Accessibility/FrontmostWindowTracker.swift` | Core focused-window/drag tracking. Currently combines global drag/up monitors and a repeating 0.12-second refresh; do not duplicate this poller in the merged app. |
| `Accessibility/MenuBarReader.swift` | Title-bar Menus: AX menu tree, native NSMenu construction, enabled/check states/shortcuts, AX press dispatch and existing Help search handoff. |
| `Overlay/TitleBarOverlayController.swift`, `TitleBarOverlayView.swift` | Title-bar Menus: floating borderless non-activating NSPanel, traffic-light avoidance, expanded/collapsed strip and popup anchoring. |
| `AppDelegate.swift` popup/hover/pinning logic and `MenuPointerEventTap` | Title-bar Menus session coordinator; share pointer infrastructure through Core but keep menu state private to the module. Preserve modal NSMenu event-tracking run-loop support. |
| `HotKey/HotKeyManager.swift`, `Accessibility/AccessibilityPermission.swift`, `UI/PermissionOnboardingController.swift` | Shared hotkeys and one onboarding flow; retain default ⌃⌥M. |
| MacWinMenu `scripts/build.sh` | Build packaging reference only. Explicitly discard per-build `tccutil reset Accessibility`, ad-hoc re-signing of installed releases, quarantine removal, automatic installation and application killing. |

MacScreenshot is a Swift 5.9 package targeting macOS 13 with no package dependencies. Its existing tests cover aspect ratios, frame adjustment and update-version handling; migrate them before refactoring. MacWinMenu is currently built with `swiftc` and AppKit/SwiftUI/ApplicationServices, so its entry point and delegate must not be copied as a second executable.

MacScreenshot's MIT copyright notice must be preserved when code is copied. No LICENSE file was present in the inspected MacWinMenu tree; **resolved 2026-11-07:** its functionality is rewritten from scratch under MIT (§0.1) and none of its code is imported, so no relicensing authority is needed.

## 3. Architecture and module contracts

Use a Swift package with one executable composition root, a shared Core library and four feature libraries. Keep pure geometry/serialization separated from AppKit/AX adapters so tests do not need permissions or real displays. System frameworks are not bundled third-party dependencies. The intended source boundaries are:

- `App`: lifecycle, menu bar shell, module registry, settings navigation and onboarding host.
- `Core`: window tracking/mutation, coordinate transforms, display inventory, permissions, pointer/hotkey routing, settings/files, updater and overlay arbitration.
- `Screenshot`: resize presets/calculations, capture adapters, clipboard output and existing screenshot UI.
- `TitleBarMenus`: AX menu reading, overlay view/controller and popup-session state.
- `Snap`: display layout selection, pure zone geometry, drag-session coordinator, preview and full-screen editor.
- `Displays`: Duo enrollment, topology fingerprints, arrangement matching, public-API transactions and visual picker.
- `Tests`: pure unit tests plus separately invoked macOS integration/UI tests.

Each feature implements `start`, `stop`, an observable readiness/error state and a settings contribution. Start/stop are idempotent. Disabling a module removes its observers, hotkeys, event consumers, timers and panels without deleting its saved data. Shared services are reference-counted: no AX tracking when no enabled feature needs it. Disabling Displays stops future automation; it does not unexpectedly rearrange screens. One central router arbitrates pointers/hotkeys, and one window tracker serves Screenshot, Menus and Snap.

Core publishes immutable `WindowSnapshot` and `DisplaySnapshot` values. AX objects remain in the AX adapter, addressed by ephemeral window handles rather than persisted pointers or PIDs. A window snapshot contains owning PID/bundle ID, AX handle, optional CG window ID, frame, capabilities and title-bar button bounds. Revalidate identity immediately before a capture or mutation. Do not inherit WindowManager's first-window-for-PID fallback when several windows could match: ambiguous capture targets require reselection, not capture of another window.

Display inventory is shared Core infrastructure; Profiles/arrangement policy belongs only to Displays. Snap uses inventory even when Displays is disabled and is not specific to the Duo. Modules do not call each other. Overlay arbitration gives the editor priority over snap preview, and preview priority over title-bar chrome; menus collapse during window drags and display transactions. Capture hides Newborg's overlays for the captured frame and restores them only if their session is still current.

AppKit and published UI state are main-actor isolated. Coalesced AX work runs on a dedicated serial execution context with finite messaging timeouts; slow or hung target apps must not block pointer callbacks or the main run loop. File parsing, capture encoding and network checks run off the main thread. Generation IDs discard stale work after a focus change, unplug, module stop or cancelled session.

## 4. Coordinates and display identity

### Absolute pixel contract

A snap layout is a set of integer rectangles in the selected display mode's **pixel canvas**, never percentages. The canvas uses the current mode's `pixelWidth`/`pixelHeight`, oriented to the screen's current rotation. Record mode logical width/height separately. On scaled Retina modes the rendering pixel canvas can differ from both physical panel resolution and AX points; show these labels explicitly rather than calling them all pixels.

Persist display-local top-left pixel coordinates. Core converts these at the boundary into the display's current global AX/CG logical coordinates using that display's mode-to-logical X/Y factors and current origin; AppKit's bottom-left panel coordinates are another explicit conversion. No global Retina scale factor and no multiplication of global multi-monitor origins by a single scale. Round only at conversion boundaries, with a deterministic edge rule so shared boundaries remain shared. Physical window placement is limited by macOS logical-coordinate precision; the preview and final readback expose any rounding or app minimum-size constraint honestly.

The full overlay spans the physical display; editable zones must lie in the usable desktop rectangle (menu bar/Dock excluded), transformed into the same pixel canvas. Store the usable rectangle used when saved, without silently rewriting zone sizes when it later changes. If changed insets make a zone invalid, mark it unavailable and offer the editor; do not proportionally fit, clip stored geometry, or move a window into hidden system chrome.

### Two identities, for different jobs

- `DisplayLayoutKey`: vendor ID, product/model ID, oriented current pixel width and height, logical mode width and height, and rotation. Exclude serial number, UUID, cable, location and physical-port identity, so equivalent model/mode screens at home, office and cabin share one layout. Scale/mode compatibility guards prevent a 4K panel at a different desktop scaling from silently changing usable sizes. Missing model IDs require user confirmation of an alias; never merge all unknown displays.
- `DisplayInstance`: local CG display UUID and serial (when meaningful), built-in flag, observed vendor/product/mode, plus optional transport/topology fingerprint and confidence. CGDirectDisplayID is session-only. Two identical simultaneous displays remain separate instances even when they share a layout key.

**Copy layout** is a single action listing only compatible connected screens: same oriented pixel canvas, logical mode dimensions, rotation and compatible usable bounds. It may cross model/vendor keys when those sizes match. It clones exact integer rectangles and assigns them to the destination; it never scales or clips. Same-key identical screens already share layouts and the UI says so. Mismatched screens are not eligible and explain why. This is stricter than merely matching a marketing label such as “4K,” to avoid wrong-size layouts on scaled desktops.

## 5. Persistent data and file formats

Store user files beneath `~/Library/Application Support/Newborg Mac Utils/`; no credentials are stored there. `settings.json`, `layouts.json` and `display-profiles.json` are UTF-8 Codable documents with integer `schemaVersion: 1`, stable layout/profile UUIDs, stable zone IDs and explicit units. Atomic write-to-temp-and-rename plus a last-known-good backup protects every save; validate before replacing live data. Files are user-readable and local; export/import uses system open/save panels. No automatic network/file sync is promised.

### Layout exchange document

The following is a complete illustrative v1 layout, not application code. In this example the 3840×2160 pixel canvas has a 3840×2160 logical desktop and a 24-pixel top inset:

```json
{
  "schemaVersion": 1,
  "coordinateSpace": "display-mode-pixels-top-left",
  "layouts": [{
    "id": "ceba00d0-6f24-4de6-b1fc-69c7ceae3cab",
    "name": "Two equal columns",
    "displayKey": {
      "vendorId": 1234, "productId": 5678,
      "pixelWidth": 3840, "pixelHeight": 2160,
      "logicalWidth": 3840, "logicalHeight": 2160,
      "rotationDegrees": 0
    },
    "usableRect": {"x": 0, "y": 24, "width": 3840, "height": 2136},
    "zones": [
      {"id": "left", "rect": {"x": 0, "y": 24, "width": 1920, "height": 2136}},
      {"id": "right", "rect": {"x": 1920, "y": 24, "width": 1920, "height": 2136}}
    ]
  }],
  "assignments": [{
    "displayKey": {
      "vendorId": 1234, "productId": 5678,
      "pixelWidth": 3840, "pixelHeight": 2160,
      "logicalWidth": 3840, "logicalHeight": 2160,
      "rotationDegrees": 0
    },
    "layoutId": "ceba00d0-6f24-4de6-b1fc-69c7ceae3cab"
  }]
}
```

Multiple named layouts per key are allowed; assignments select the active one. Zones are positive-size, non-overlapping rectangles with stable IDs; gaps are allowed. Export includes selected layouts and their keys but omits machine display serials, topology and local settings. Import offers preview and explicit replace-or-duplicate conflict handling, verifies references/bounds/overflow, and rejects unknown schema versions without changing existing files. Limit imports to 5 MB, 100 layouts and 256 zones per layout; reject non-integral coordinates, overlaps, duplicates and invalid dimensions with a field-specific message.

### Settings and display profiles

`settings.json` records module enablement, configurable snap modifier (Shift by default), menu hotkey, feedback preferences and auto-restore enablement. Fresh install shows onboarding and enables features after their required grants; no repeated prompt loop. Existing app preferences are imported only through an explicit one-time migration action, leaving the originals unchanged.

`display-profiles.json` contains enrolled Duo instance identities/aliases (upper/lower), host-local topology records, observed connection sequences with confidence, and saved profiles. Each profile contains ID, name, arrangement enum (`left`, `right`, `tent`, `topStrip`), connected-instance signature, optional validated per-instance port fingerprints, origins in **global logical display coordinates**, mirror-source instance references and expected mode information. Store screen-enabled intent separately as `enabled`, `disconnectedRequired` or `unsupported`; never pretend a black surface is a disabled monitor. Instance references are resolved to current IDs before application. A short history retains the previous confirmed configuration for Undo/recovery.

A combination key is a canonical sorted multiset of enrolled connected display instances and, only when validated stable, their host port fingerprints. Include built-in-display presence/lid topology and relevant mode compatibility. Do not include transient display IDs. Connection order is an optional observed hint, never authoritative physical orientation evidence. Missing/colliding serials, unstable UUIDs or ports lower match confidence and force the picker rather than guessing. Exporting layouts does not export machine-specific display profiles.

## 6. Screenshot module

Preserve aspect-ratio resizing with width/height preservation, exact-size presets, screen-edge accommodation, current target-window card, feedback and tight no-shadow capture to PNG/TIFF clipboard. Keep current resize semantics in migration tests; the new Snap pixel contract must not silently reinterpret old Screenshot preset values (the existing AX resize path uses logical points even where its UI says pixels). Label the Screenshot coordinate meaning truthfully in the merged UI and document capture output pixel dimensions separately.

Use an adapter for capture: retain the macOS 13-compatible path while supporting current public capture APIs on newer systems where legacy CG capture is unavailable. The CLI fallback must be asynchronous, time-bounded, cancellable and argument-array based. Prepare valid image data before modifying the clipboard. Frame capture can include overlapping content; request confirmation before using it when window-only capture failed. Protected/unavailable windows fail with an explanation instead of a misleading success. No saved screenshots or network upload by default.

## 7. Title-bar Menus module

Retain ⌃⌥M, the frontmost app's AXMenuBar strip positioned over the focused window title bar, non-activating NSPanel behavior, traffic-light clearance, native dropdowns, check/disabled states, shortcuts and Help search behavior. Preserve deliberate click-to-pin, hover navigation, outside-click dismissal, grace period and collapse after an action. Resolve menus lazily and invalidate on app/window/session changes rather than retaining a global menu tree.

Extract MacWinMenu AppDelegate's menu session into a dedicated coordinator. Its existing listen-only pointer tap during modal NSMenu tracking must remain compatible with event-tracking run-loop modes. AX press/search actions target only the still-current owner; never dispatch to an app that became frontmost meanwhile. Unsupported/custom menu bars show “This app does not expose menus” and keep the system menu bar untouched. Do not draw over full-screen/protected/system windows or steal focus. Module stop, screen lock, sleep, Space change and display reconfiguration dismiss stale panels.

Stable bundle identity and Developer ID signing replace MacWinMenu's build-time TCC resets. Newborg has its own permission grant, distinct from either old app; it cannot inherit the grants merely by copying their source.

## 8. Snap module: interaction and geometry

### Drag/snap event flow

1. Core receives mouse-down/drag/up and modifier changes through a shared minimal public event-monitoring adapter. Track a candidate window handle on mouse-down; confirm a **move** by an AX origin change while the left button is held. Content selection, scrollbar dragging and pure resize must not activate snapping. Do not depend solely on the existing frontmost-window poller.
2. When a confirmed move has Shift held (or the configured modifier), resolve the pointer's display and its active compatible layout. A non-activating, click-through overlay shows all zones. Modifier release hides the overlay and clears pending snap; holding it again during the same move restores it. Do not consume or synthesize ordinary drag input.
3. Interior hover selects one zone. Within a 12-logical-point boundary band, consider adjacent zones whose touching edges/corner meet there. At a two-zone boundary select both; at a four-zone junction select all four when their union is rectangular. Use 3-point hysteresis to avoid flicker. Ties use stable zone-ID ordering. Distances are UI logical points converted per display, not stored proportions.
4. Compute the exact union and its bounding rectangle. A macOS window is rectangular: combine zones only when their union fills that bounding rectangle without gaps/overlaps. L-shaped/disconnected candidates reduce deterministically to the hovered interior zone (or nearest zone if in a gap) and preview that result; never silently include an unselected zone or empty hole. Zone gaps do not automatically bridge.
5. Mouse-up while the modifier remains down commits exactly the previewed rectangle. Revalidate window identity, AX mutability, layout generation, topology and bounds. Apply origin/size through Core once, read back and report minimum-size/OS constraints. No repeated tug-of-war with the app. Escape, module disable, permission loss, lock, display change or window destruction cancels without mutation.

A window can snap only within one display at a time. Cross-screen moves use the pointer's destination display, not the original window's top-left corner. Unsupported/full-screen/modal/system windows do not snap. Coexistence with macOS tiling and BetterSnapTool is documented: the default modifier is configurable and users should disable conflicting gestures in the other manager. The app does not alter another utility's settings.

### Full-screen overlay editor

“Edit layout” opens on the actual chosen display, showing its real desktop beneath a translucent editing layer, zone names/dimensions and a compact toolbar. This is an overlay, not a new macOS full-screen Space. Other screens stay usable. Save commits a validated layout atomically; Cancel/Escape restores the last saved layout. Keep a local undo/redo stack throughout editing and warn on closing dirty work.

Drag edges/corners directly; shared edges form a linked divider so resizing one side resizes the adjacent side without cracks or overlap. Split horizontally/vertically; merge a selection only if its exact union is rectangular. Multi-select via click with Command, then Equal Width/Equal Height or Distribute. Equalization operates within the selected group's existing outer span, propagates linked shared boundaries and preserves non-overlap; integer division remainders are distributed by stable left-to-right/top-to-bottom order (at most one-pixel difference). If linked neighbors cannot remain valid, disable that operation and explain rather than modifying unselected geometry unpredictably. Numeric dimension entry and keyboard nudging provide exact pixel control.

Dragged edges snap within 8 logical points to same-axis zone edges and a bounded snapshot of underlying on-screen application-window edges, transformed to layout pixels. Exclude Newborg/system/off-screen windows; refresh that snapshot only on relevant changes, not on every pointer frame. Show alignment guides and dimensions; Option temporarily bypasses editor magnetism. Clamp to usable bounds and minimum 32 logical-point-equivalent zone width/height, reject overlap, and validate again on Save. Zoomed editor UI does not change the integer storage units. Resize constraints and shared-edge edits use one pure geometry engine for editor, preview and final snap.

## 9. Displays module: capabilities and safe arrangement

### Honest discovery limits

Enroll the upper and lower Duo screens once with a visual identify action and user-readable names. Public Core Graphics UUID/vendor/product/serial information distinguishes instances when the hardware exposes it. Count **enumerated display endpoints**, not cables: one cable may carry multiple endpoints through a dock, DisplayLink or MST arrangement, and a power-only cable is invisible as a display. The Mac cannot determine which side of the Duo a cable is plugged into, physical left/right placement, tent orientation, or whether the upper screen is physically above the MacBook.

Investigate read-only public IOKit/IORegistry transport ancestry on Kim's Mac for a stable host connector fingerprint. Registry access is public but many property names/topologies are not a guaranteed connector-identity contract; do not use undocumented control APIs or assume Intel and Apple Silicon expose identical ancestry. Avoid treating the deprecated `CGDisplayIOServicePort` route as a portable solution. USB/Thunderbolt, docks, wake, swapping identical cables and reboot can change paths. Store host-port identity only after repeatability tests; show “Port unknown” otherwise. Never claim that cable connection order proves orientation. Record sequence as a diagnostic/optional preference, not a prerequisite for the app to function.

Known **unambiguous** combinations restore their last confirmed choice when automation is enabled. If a combination supports several physical arrangements with indistinguishable signals, or confidence is insufficient, present a compact visual picker for Left / Right / Tent / Top strip; let Kim choose and remember that last choice, but label it remembered rather than physically detected. A menu bar override is always available. Debounce reconnection bursts so the first of two cables does not immediately apply the wrong one-screen profile.

### Arrangement definitions

- **Left / Right:** external Duo screens form their saved relative stack on the selected side of the MacBook. A visual diagram allows direct arrangement adjustment and saves exact logical origins; first use learns upper/lower stack order rather than guessing the cable order.
- **Tent:** both Duo endpoints mirror the upper endpoint's content, with the external mirrored desktop placed beside the MacBook at its saved origin. The MacBook remains an independent desktop, not an unintended third mirror. Mirror compatible modes are verified; if unavailable, keep the existing setup and explain. No automatic rotation is promised: opposite physical viewing directions do not establish a software rotation requirement, and rotation is outside v1.
- **Top strip:** only the enrolled upper endpoint is active and its desktop is placed centered directly above the MacBook, with a saved user-adjustable horizontal offset. If a lower endpoint is still connected, treat the mode as awaiting disconnection unless a documented supported public enable/disable facility has been verified on the supported OS/hardware.

The specified public APIs expose origins, modes and mirroring, but do **not** provide a general documented per-screen enable/disable function. Therefore the v1 supported top-strip workflow asks Kim to unplug/disable the lower endpoint through the display's own controls or available macOS Settings, then positions the upper screen. Likewise re-enabling requires reconnecting/enabling the endpoint. Offer an inline instruction and Settings link; do not claim that mirroring, blacking out, sleeping or moving a screen off-screen disables it. No private `CGS` calls, root scripts or third-party display daemon are allowed. Add direct enable/disable only after documenting a public supported API and tests; lack of that capability does not block the arranger's other modes.

### Display reconfiguration event flow

1. Register `CGDisplayReconfigurationCallback` and sleep/wake/session notifications while Displays is enabled. Callback work only enqueues a generation change. Pause Snap/editor and hide stale overlays.
2. Wait for 750 ms of quiet topology, bounded by 3 seconds from the first event, then re-enumerate displays, modes and available identities. If still unstable, show a pending picker state and do not apply. Never match on ephemeral display IDs.
3. Canonicalize the connected combination and resolve one profile at high confidence. Unknown/ambiguous combinations show the picker on the built-in display (or current main display if clamshell). A missing built-in screen makes an incompatible MacBook-origin profile ineligible, rather than guessing.
4. Snapshot the current configuration and validate all targets, mirror compatibility and built-in safety. Use `CGBeginDisplayConfiguration`, `CGConfigureDisplayMirrorOfDisplay` (including explicit unmirroring when leaving Tent), `CGConfigureDisplayOrigin`, and `CGCompleteDisplayConfiguration` with session scope. On any staging error call `CGCancelDisplayConfiguration`; never persist partial state. Do not change resolution simply to make an incompatible profile fit.
5. A manual/new profile application requires “Keep arrangement” within 15 seconds; otherwise revert to the previous valid snapshot. Keep the confirmation on the built-in/main display with keyboard acceptance/revert. A previously confirmed high-confidence automatic restore shows an Undo action and retains its previous snapshot without demanding another confirmation every reconnect.
6. Read back effective origins/mirroring before declaring success or persisting the last confirmed choice. Ignore self-generated callbacks using expected topology plus generation token; after settling, refresh shared inventory and re-evaluate layout compatibility. Do not enter a feedback loop that fights changes Kim makes in System Settings.

Recover only onto currently connected displays after an unplug; never replay IDs from the old topology. Maintain at least one usable non-mirrored desktop and keep dialogs accessible. On transaction/revert failure, stop automation, preserve saved data and direct the user to System Settings with an actionable explanation. No destructive changes to system display preference files.

## 10. Permissions, safety and failures

One onboarding window explains Accessibility (read menus/windows, move/resize) and Screen Recording (capture only). Request Screen Recording when capture is enabled/first used, not merely because Displays is enabled. Request Accessibility with the public AX trusted-process prompt; system grants still require the user. Event listening may require Input Monitoring depending on OS and event-tap behavior: detect creation/listening failure, explain that separate OS grant if required and degrade to available actions. “One onboarding” does not promise macOS merges separate consent categories into one grant. No Apple Events/Automation or Full Disk Access permission is required by design.

The app is Developer ID distributed and hardened-runtime signed, not Mac App Store sandboxed: it needs public cross-app AX control. Do not describe Accessibility permission as OS sandbox isolation. Minimize privileges anyway: no arbitrary shell execution from settings/imports, no root, no keyboard logging, no screenshot storage, no uploading window titles or hardware serials. Event callbacks inspect only necessary pointer/modifier state. Redact titles and serials from normal logs; diagnostic export is explicit and local.

| Failure | User-visible behavior and recovery |
| --- | --- |
| AX denied/revoked or input tap unavailable | Suspend dependent automation, dismiss overlays, keep settings/Displays available; show the exact permission and Settings action, no automatic TCC reset. |
| Unsupported/closed/hung target window | Cancel current operation; finite timeout, brief message, no unbounded retries or different-window fallback. |
| Window rejects a frame/minimum size | Read back actual result and explain; preserve layout and offer Undo when safe. |
| Invalid/corrupt/imported JSON or unsupported schema | Keep current in-memory data and original file, offer last-known-good recovery; never silently overwrite. |
| Display disconnect/sleep/mode change mid-session | Cancel editor/drag transaction; retain dirty draft for explicit recovery only when its display key is compatible. |
| Unreliable port identity or mirror capability | Picker or explicit unsupported state; no speculative automatic change. |
| Offline/rate-limited update service | Current app keeps running; retry only by user action, readable error. |
| Missing signing/notarization/relicense authority | Block public release; do not bypass Gatekeeper, replace signatures or ship unclear-licensed code. |

## 11. Performance and verification

Target idle CPU is approximately zero; no screenshot polling, display polling, constant menu-tree traversal or permanent display-link rendering. Prefer NSWorkspace/AX notifications plus pointer events, coalesce dirty-state refreshes, and use bounded fallback polling only while interacting with an app that does not send needed notifications. Replace the existing permanent 0.12-second tracker timer, not multiply it. Disabled modules must have zero active feature timers/monitors/panels. Build panels lazily, release capture buffers and menu trees promptly, and keep geometry caches bounded.

Measure the originals and merged build on the same Mac/OS/workload before claiming no regression. Capture 5-minute steady idle CPU, resident/physical-footprint memory, wakeups, active drag latency and capture timings; also cycle 100 captures/menu openings and 100 display/overlay sessions for retention growth. With only an original feature enabled, the merged app must not regress that original's measured steady-state CPU/memory beyond instrument noise. With all modules enabled, steady idle CPU/memory must not exceed the two originals running together beyond repeatable measurement noise, and cannot grow across repeated sessions. If it does, optimize or block release; do not silently relax the requirement. Compare active drag responsiveness and capture latency too, aiming for next-frame preview at the display refresh rate without high-rate AX calls.

### Unit and integration acceptance tests

- Geometry: integer splits/merges, linked dividers, equalization remainders, minimum sizes, boundary bands/hysteresis, corner intersections, exact union vs bounding-box holes, gap/L-shape rejection, overlap/overflow and stable tie-breaking. Property tests cover random valid layouts and round-trips.
- Coordinates: Retina/non-Retina/scaled modes, negative display origins, above/below monitors, rotation identity, usable insets and rounding; no global-scale assumptions.
- Identity: equivalent model/mode monitors share keys regardless of serial/location; resolution/scale/rotation changes do not; unknown vendor/product requires an alias; copying mismatched sizes is rejected without clipping.
- Combination matching: canonical endpoint order, missing/duplicate serials, swapped cables, validated/unknown/unstable ports, changed display IDs, reboot, docks, one/two endpoints, clamshell and ambiguous arrangements. Test that uncertainty always prevents blind restore.
- Serialization: strict v1 validation, round-trip export/import, ID conflicts, malicious/oversized documents, atomic-write failure and last-known-good recovery.
- Module lifecycle: repeated start/stop, permission revocation, shared tracker ownership, no dangling monitor or timer, cancellation generations and overlay priority.
- Snapshot existing Screenshot ratio/frame/version tests before refactoring. Integration tests verify correct active-window selection among same-app windows, no-shadow clipboard PNG/TIFF and protected-window failures.
- Menu regression: ⌃⌥M, traffic-light avoidance, hover/pinned popup switching including native NSMenu tracking loop, nested menus, Help search, non-activation and no stale AX actions after app switch.
- Snap integration: modifier press/release mid-drag, text drag vs window drag vs resize, cross-screen moves, boundary union, app minimum sizes, Escape, lock, unplug, and coexistence with macOS tiling.
- Display adapter tests use a fake transaction backend for errors/revert/callback loops; opt-in hardware tests cover Left/Right/Tent/Top strip, timeout revert and preserving the MacBook desktop. Hardware tests never run unattended against Kim's working display arrangement.
- Consumer review: screenshot/settings visual checks in light/dark, keyboard and VoiceOver editor/picker paths, 4K/Retina UI readability and permission recovery without diagnostic jargon.

## 12. Packaging, update channel and public distribution

The intended artifact is a signed, notarized and stapled `Newborg Mac Utils.app` inside a signed DMG, distributed through GitHub Releases, with an explicit “Check for Updates…” action. Use stable bundle ID `fi.iki.kny.NewborgMacUtils` and stable signing identity so ordinary rebuilds/updates do not need TCC resets. Developer ID credentials/certificates must already be available through approved signing facilities; never commit them or claim ad-hoc signing is equivalent. The first build targets Apple Silicon; Intel distribution is gated on a verified x86_64 build/test on an appropriate self-hosted Mac and must not be advertised until tested.

Retain the existing update manifest/version comparison concept but use a Newborg endpoint and strict semantic-version validation. The manifest contains schema version, version, minimum macOS, release notes, HTTPS DMG URL and SHA-256. Manual check displays notes, platform compatibility and download action. V1 opens the signed DMG for the user to install: no self-modifying installer shell script. Never carry over UpdateManager's current quarantine stripping or ad-hoc re-signing; verify Developer ID/notarization rather than destroying them. No silent downloads/installations, startup network checks or GitHub tokens embedded in the app.

**Private repository does not mean public Releases.** Releases/assets on `newborg-mac-utils` remain private. Keep the authoritative release there for Kim/collaborators, then deliberately publish only approved signed DMG/checksum/manifest bytes under `newborg-labs` public Pages at `apple/newborg-mac-utils/`. Public download buttons and the app's update manifest use that Pages mirror, not an unauthenticated private-release URL. Verify an anonymous browser can download and validate the same checksum before announcing availability. If artifacts outgrow Pages limits, stop public publication and request an approved public artifact host; do not make the source repo public automatically.

CI/builds run only on self-hosted `kny-mac`, not GitHub-hosted runners. No workflow is added by this spec-only commit. Later workflows queue/defer heavy compilation, signing/package work and tests while the Finnish spot price exceeds 8 c/kWh including VAT; fail closed if the current guard state is unavailable. Honor the local price guard and resume cleanly outside blocked periods. No Mac work or price check is necessary to write this specification. No Windows runner is required for this macOS product.

## 13. Newborg Labs site — separate later deliverable

Create `knybbe/newborg-labs` privately later, with intentionally public Pages at `https://knybbe.github.io/newborg-labs/`. Do not create or publish it in this spec-only step. Private-repo Pages requires a suitable GitHub plan; verify that eligibility before provisioning. The site contains:

- `/`: Newborg Labs landing with Apple, Microsoft and Google category cards and sister-site links.
- `/apple/`: Newborg Apple Labs; Newborg Mac Utils feature card, macOS requirement, permission explanation, version, release notes and public signed-DMG download when available.
- `/microsoft/`: Newborg Microsoft Labs; WinScreenshot card using its verified existing public destination, not an invented URL.
- `/google/`: Newborg Google Labs; honest “No projects published yet” placeholder with navigation, no fake release/download button.
- Header/breadcrumb navigation back to the main hub; footer links to `https://knybbe.github.io/newborg-spatial-labs/` and `https://knybbe.github.io/newborg-trimble-labs/`. Reverse links in sister sites are separate approved changes, not made by this spec commit.

Reuse the inspected sites' Modus-inspired visual language: blue `#0063a3`/highlight `#019aeb`, light background `#f1f1f6`, dark background `#171c1e`, dark cards `#353a40`, compact sticky branded header, 16px-radius cards, badges/chips, short descriptions and clear primary/secondary actions. Support System/Light/Dark theme selection and small-screen touch targets of at least 44px. Prefer compact Trimble-style icon strips for category cards and app screenshots where useful. Static HTML/CSS with minimal JavaScript is sufficient; content/navigation/downloads remain usable without JavaScript. No model-cache controls, unrelated AI runtimes or analytics are needed.

The sister sites bundle Open Sans under OFL, which is **not** in Kim's approved licence list. Do not copy that font merely for visual consistency. Use the system font stack, and use only independently verified MIT Modus icons/tokens or original graphics; preserve the overall visual language without importing prohibited assets. Site dependency/asset audit allows only MIT/BSD/Apache/zlib/PSF-2.0/IJG. No GPL/LGPL/AGPL/MPL or unapproved font licences. Public builds contain only intentionally public text/assets, never private source, serials, configuration, work-account material or credentials. Later site workflows also use self-hosted runners only.

## 14. Milestones and review gates

1. **Written spec (this task):** private repo, MIT LICENSE, README stub and this document only; self-review then Kim's review. No Swift sources, package scaffold, CI, installation or Labs publishing.
2. **Implementation planning and feasibility:** after Kim accepts the written spec, produce an implementation plan. Verify MacWinMenu redistribution authority, record original performance baselines, test actual Duo endpoint identity/port stability and mirroring with Kim's consent, check signing readiness and private-repo Pages eligibility. Record evidence and which documented fallback applies; do not let unproven detection hold up the manual picker.
3. **Consolidation:** import eligible source with attribution, preserve existing behavior/tests, one shell/shared services/onboarding, correct signing identity, no build-time permission resets. Obtain parity review before adding new automation.
4. **Snap foundation/editor:** pure geometry tests, pixel/point transforms, JSON import/export and full-screen direct manipulation, then modifier-drag union preview/commit and target-app regression review.
5. **Displays:** enrollment/picker and safe manual transactions first, then confidence-gated remembered restore, callback debouncing and recovery. Demonstrate supported tent mirroring and top-strip disconnection fallback on the actual hardware.
6. **Hardening and delivery:** performance/no-retention regression gates, permission/failure/accessibility tests, self-hosted price-guarded build, Developer ID/notarized DMG and manual update verification. No public release while an ownership/signing gate is unresolved.
7. **Labs:** separate site implementation/review, private repo/public Pages, category content and public approved artifact mirror; anonymous download checks before publication announcement.

Each milestone is independently reviewable. This document is not an implementation plan and does not skip Kim's written-spec review gate.

## 15. Explicit feasibility questions and resolved fallback decisions

These are evidence gates with fixed safe behavior, not unspecified product requirements:

1. **Host connector identity:** does Kim's exact Mac/cabling/dock expose a repeatable public registry fingerprint across unplug/wake/reboot? Until proven, port identity is unknown and ambiguous combinations use the picker. The side of the Duo connection is not detectable.
2. **Endpoint identity/count:** do the Duo's upper/lower screens expose distinct stable UUIDs/serials and does each cable map to a screen? Enroll visually; never equate display count with cable count, and require a picker if identities collide.
3. **True disable:** no general documented public API is established. V1 uses physical/display-control disconnection for top strip and never claims a mirrored/blackened endpoint is off.
4. **Source rights — resolved 2026-11-07:** Window Menu is a clean-room MIT rewrite; no MacWinMenu code is imported. MacScreenshot's MIT notice is preserved in `THIRD_PARTY_NOTICES.md`.
5. **Hosting — resolved 2026-11-07:** DMG/checksum/manifest are mirrored to public `knybbe/newborg-labs` Pages as planned in §12. Still open: verify working Developer ID/notarization and private-repo Pages eligibility before the first public release. No bypass, embedded GitHub credentials or accidental source publication.

No new requirements answer is needed to review the spec: the fallback paths above are explicit. Hardware-dependent evidence is collected only during the later feasibility milestone.

## 16. Self-review record

Reviewed for scope, completeness, ambiguity and contradictions on 2026-11-06:

- Only specification, README and MIT licence are committed; app code and site work wait for review.
- Pixel rectangles are absolute; same-size copy does not scale/clip; per-instance display arrangement identity is separate from shared layout identity.
- Pixel/point/Retina conversion, usable bounds and old Screenshot preset semantics are explicitly distinguished.
- Rectangular combined zones do not silently fill holes; linked edits and equal-size integer rounding have deterministic rules.
- Endpoint count is not cable count; ports/order are confidence-gated hints, not physical-side sensors.
- Tent mirrors only the two Duo endpoints; top strip's unsupported disable path has an honest physical-disconnection fallback.
- Private Releases cannot serve anonymous users; the public Pages artifact mirror resolves distribution without exposing private source.
- Existing updater/TCC-reset behavior is not carried into signed releases; permissions and licensing/signing gates remain explicit.
- Sister-site OFL fonts are not copied under the stricter licence allowlist; system fonts preserve compliance.
- Performance, permission, geometry, display recovery and acceptance tests have release gates; no unresolved placeholders are left in the specification.

### Public API reference

Apple, [Configuring Displays Using a Transaction](https://developer.apple.com/library/archive/documentation/GraphicsImaging/Conceptual/QuartzDisplayServicesConceptual/Articles/DisplayTransactions.html), inspected 2026-11-06: public transaction/origin/mode/mirroring scope. Hardware/port detection claims above are intentionally conditional and require evidence on Kim's machine rather than relying on undocumented registry keys.
