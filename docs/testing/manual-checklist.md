# v0.1 manual checklist (needs Kim's Mac, permissions and hardware)

Run `scripts/build-app.sh` and open `build/Newborg Mac Utils.app` (or install a signed DMG). Grant Accessibility (and Screen Recording for captures) when asked.

## Screenshot
- [ ] Focus a Finder/Safari window, open the menu bar popover: the card shows that app, title and size in points.
- [ ] The target card names the focused window (not “No window selected”), even while loginwindow shield windows or a dismissed Spotlight window exist in the window list.
- [ ] Switch between several apps (TextEdit, Terminal, Safari, Edge or Chrome with more than one window, an Electron app such as Cursor if present): the card follows the front window of the last app you clicked, including after reopening the menu-bar popover. Resize and Copy Window Screenshot apply to that window.
- [ ] 16:9 with "keep width" and "keep height"; a 40:9 that overflows the screen scales down and moves left/up. The window actually changes size, and the status line reports the new points size.
- [ ] Exact 1920 × 1080; custom size Apply.
- [ ] Copy Window Screenshot: paste into Preview → no shadow, pixel size matches the message.
- [ ] Without Screen Recording: friendly message + Settings opens; nothing put on the clipboard.
- [ ] After installing an update over the previous signed build: Screen Recording and Accessibility still Allowed without a re-grant; a window screenshot still copies. If capture fails while the toggle looks on, use Reset & re-grant, allow again, and reopen the app.

## Window Menu
- [ ] Expand the title-bar strip, then right-click a menu title (File, Edit, …): the strip stays visible and that menu opens; choosing an item still works. A left-click outside the strip still collapses it.
- [ ] Open the macOS Apps grid (the full-screen launcher). Right-click an app icon: the grid stays open and the context menu appears; choosing an item still works. The Window Menu strip must not appear over the grid. Quit Mac Utils and repeat if you need to compare with 0.1.7.
- [ ] Hover band appears over the traffic lights; expands to a full-width title-bar strip of the focused window; follows moves/resizes (hides while moving).
- [ ] Hover expands, leaving collapses after a short grace; click pins; ⌃⌥M toggles.
- [ ] Clicking File/Edit/View opens the native menu with shortcuts, checkmarks, disabled items and submenus; choosing an item runs it.
- [ ] Help → "Search Help…" opens the app's real Help menu.
- [ ] App switch, full-screen window, sleep and Space change hide the strip; no focus is stolen.
- [ ] An app without AX menus shows "This app does not expose menus".

## Snap
- [ ] Create Layout on each screen; templates; split/merge; equal widths/heights (incl. remainder ≤ 1 px); delete; undo/redo; numeric X/Y/W/H; arrow nudge; Esc asks before discarding.
- [ ] Edge drag snaps to other zones and to window edges underneath; ⌥ bypasses.
- [ ] With Snap and Window Menu both on, open the menu bar popover and click every control (toggles, buttons, Settings): all respond; repeat after a Shift-drag.
- [ ] Shift-drag a window: zones appear on the pointer's screen; boundary selects both, junction selects four; release Shift hides; press again restores; drop fills exactly; app minimum size shows a message.
- [ ] Text selection, scrollbars and window resizing do not trigger snapping.
- [ ] Shift-drag a window a few pixels and release at once, 20× in a row (also on a slow app); then a normal Shift-drag still shows zones and snaps.
- [ ] After sleep/wake, and after lock/unlock (or a fast user switch), Shift-drag still snaps without restarting the app.
- [ ] `log show --last 1d --predicate 'subsystem == "fi.iki.kny.NewborgMacUtils"'` shows recovery lines when they happen (e.g. "Pointer monitors reinstalled (reason: wake)", "Stuck snap state reset", "Drag tap re-enabled") and nothing per event.
- [ ] Copy to: only screens with the same pixel size listed (scaling may differ); others show why. A copy onto a screen with a different menu bar/Dock is adjusted to fit; Undo puts back the previous grid.
- [ ] Two identical 42" 4K monitors share one layout.

## Snap fixes (0.1.16)
- [ ] Shift-drag a window taller than the target zone (e.g. a full-height Safari/Chrome/VS Code window) into a bottom zone and into a full-height column: it ends exactly at the top of the Dock, never under it or at the screen bottom. Repeat with the Dock on the left/right and with a 1.5x "looks like" mode.
- [ ] Same with VoiceOver on (AXEnhancedUserInterface) and with an Electron app (Slack, VS Code): the height is applied, and VoiceOver still works afterwards.
- [ ] An app with a minimum size larger than the zone (e.g. System Settings) shows the "limits its size" toast and stays fully above the Dock.
- [ ] Copy to / Paste Grid onto a screen whose menu bar or Dock differs: zones tile the usable area edge to edge (no strip without a zone, no overlap); windows snapped into neighbouring zones don't overlap.

## Snap grid transfer (0.1.15)
- [ ] `NewborgMacUtils --selftest-gridtransfer` prints only PASS lines and `GRIDTRANSFER_SELFTEST PASS`; the clipboard text is the same afterwards.
- [ ] Settings › Snap › Layouts: change a screen's scaling (or unplug it) → its grid is listed under "Saved screens that aren't connected" with its name, pixel size and an "Inactive" badge; no Edit Layout there. The popover shows "N saved screens aren't connected — see Settings › Snap."
- [ ] Inactive row: Copy to lists only connected screens with the same pixel size; with none, a reason line appears instead of a disabled button.
- [ ] Copy Grid on a connected and an inactive row → "Copied “…” (W × H px) to the clipboard."; on a screen without a grid → "This screen has no saved grid yet."
- [ ] Paste Grid… with: a Windows grid (docs/fixtures/snap-grid-golden-windows.json), a Mac grid, plain text, a grid for another pixel size, a grid with schemaVersion 2 → confirmation sheet (thumbnail, source, size, layout, "adjusted" note, replaces line) or a friendly error. Apply → message with Undo; Undo restores the previous grid (or none).
- [ ] Grid pasted from Newborg Win Utils snaps windows into the same visual columns/rows on the Mac; a grid copied here pastes on Windows.
- [ ] Rows wrap cleanly at the 680 pt minimum Settings width, light and dark; VoiceOver reads "Copy grid to clipboard", "Paste grid from clipboard", "Undo".

## Displays (Zenbook Duo — never run unattended)
- [ ] Settings › Displays: Identify shows A/B on each Duo screen; save Upper/Lower.
- [ ] Left / Right / Tent / Top Strip each apply, show Keep/Go Back with a 15 s countdown, and revert on timeout.
- [ ] Tent: lower mirrors upper, MacBook stays independent; leaving Tent unmirrors.
- [ ] Top Strip: upper centred above the MacBook; instruction to switch off/unplug the lower screen.
- [ ] Automatic restore: unplug/replug restores the kept arrangement once (no fighting manual System Settings changes); Undo works.
- [ ] Copy Display Diagnostics with the Duo connected via each port/cable; compare framebuffer paths across replug/sleep/reboot (port-fingerprint study).

## Caps2Ctrl (0.1.13, state rules 0.1.14)
- [ ] Before: save `defaults -currentHost read -g > /tmp/global-before.txt` and `hidutil list` for comparison.
- [ ] Settings › General shows the Keyboard card; light and dark look like the other cards. With 2 of 4 keyboards mapped the toggle is Off and says “On for 2 of 4 connected keyboards.” No Input Monitoring prompt appears.
- [ ] Turn Caps2Ctrl on: Caps Lock acts as Control at once on every connected keyboard (internal, Razer, Logitech receiver, AX68004). System Settings › Modifier Keys shows Control for Caps Lock on each.
- [ ] Other mappings unchanged: `defaults -currentHost read -g com.apple.keyboard.modifiermapping.5426-620-0` still has the fn pair and the identity pair, same order; the 1133-50504 and 5426-550 keys (disconnected) are byte-identical to before.
- [ ] Connect a keyboard that has no mapping while Caps2Ctrl is on: within ~2 s Caps Lock is Control on it.
- [ ] Quit and relaunch with Caps2Ctrl on: `--perf-probe` ready time unchanged; mappings re-checked in the background.
- [ ] Turn Caps2Ctrl off: Caps Lock is Caps Lock again on every connected keyboard; keys that did not exist before are gone; `diff` against `/tmp/global-before.txt` shows only the Caps entries Newborg found already on (internal, Razer 620). `defaults read fi.iki.kny.NewborgMacUtils caps2ctrl.stash` is empty/absent.
- [ ] With Caps2Ctrl off: `--perf-probe` ready time and idle CPU match 0.1.12.
