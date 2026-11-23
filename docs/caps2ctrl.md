# Caps2Ctrl (since 0.1.13)

*Settings → General → Keyboard → Caps2Ctrl* makes Caps Lock work as Control on your keyboards. It is off by default.

## How it works

Newborg uses the macOS per-keyboard modifier mapping — the same setting as **System Settings › Keyboard › Keyboard Shortcuts… › Modifier Keys**. Nothing runs in the event path and no permission is needed.

* **Which keyboards** — keyboards connected now, found in the IORegistry (HID services with primary usage Generic Desktop / Keyboard, one per vendor-product). Newborg does not use Input Monitoring, so there is no permission prompt. Keyboards that are not connected are never touched.
* **Where** — per keyboard, in the `-currentHost` global preferences, key `com.apple.keyboard.modifiermapping.<VendorID>-<ProductID>-0` (decimal ids). Its value is a list of `{HIDKeyboardModifierMappingSrc, HIDKeyboardModifierMappingDst}` pairs.
* **What** — Caps Lock (`0x700000039`) → Control `0x7000000E4`, exactly what System Settings writes when you pick “Control”, so System Settings shows it as Control. Caps Lock → `0x7000000E0` (Left Control) also counts as on.
* **Your other mappings stay** — order, identity pairs, fn mappings and anything else in the list are kept as they are. If Caps Lock already had a mapping (for example Escape), Newborg changes that entry in place and remembers the old destination.
* **At once** — after saving the preference, Newborg runs `/usr/bin/hidutil property --matching '{"VendorID":…,"ProductID":…}' --set '{"HIDKeyboardModifierMappingPairs":[…]}'` with the keyboard's full list, so the change works without reconnecting the keyboard or logging out.
* **What Newborg remembers** — the first time it changes a keyboard, it stores whether the preference key existed and what Caps Lock was mapped to before, in its own defaults (`caps2ctrl.stash`, never in the global domain), and whether to keep applying (`caps2ctrl.autoApply` in `settings.json`).
* **New keyboards** — only while you have Caps2Ctrl turned on in Newborg: shortly after launch (in the background) and when a keyboard is connected, Newborg applies it to keyboards that lack it. With Caps2Ctrl off there is no launch work, no notification and no timer.

The toggle shows **On** whenever Caps Lock is already Control (Left or Right Control) on any connected keyboard, no matter who set it up: System Settings, another tool or Newborg. When only some keyboards have it, a note says so (“On for 2 of 4 keyboards.”); turning the toggle off and on again applies it to all of them. The state is read when Settings → General opens and again when a keyboard is connected while it is open. Values stored as integers or as reals (System Settings sometimes writes `<real>`) both count. (Since 0.1.14; 0.1.13 showed On only when every keyboard had it.)

## Undo

* **In Newborg** — turn Caps2Ctrl off. For every connected keyboard Newborg removes Caps Lock → Control, puts back the earlier non-Control Caps Lock mapping it remembered (otherwise Caps Lock goes back to the default), and deletes the preference key again if Newborg created it. This includes Caps Lock → Control that was set up in System Settings; all other mappings stay.
* **In System Settings** — Keyboard › Keyboard Shortcuts… › Modifier Keys, pick the keyboard, set Caps Lock back to “⇪ Caps Lock”. Newborg won't change it back unless Caps2Ctrl is on in Newborg.
* **By hand** (one keyboard, here vendor 1133 product 50475):

  ```bash
  defaults -currentHost read -g com.apple.keyboard.modifiermapping.1133-50475-0     # look first
  defaults -currentHost delete -g com.apple.keyboard.modifiermapping.1133-50475-0   # only if it held nothing else
  hidutil property --matching '{"VendorID":1133,"ProductID":50475}' --set '{"HIDKeyboardModifierMappingPairs":[]}'
  defaults read fi.iki.kny.NewborgMacUtils caps2ctrl.stash                          # what Newborg remembered
  ```

A keyboard that was not connected when you turned Caps2Ctrl off keeps its mapping (Newborg never touches disconnected keyboards). Connect it and turn Caps2Ctrl on and off again, or use System Settings.

## Command line (testing)

`"/Applications/Newborg Mac Utils.app/Contents/MacOS/NewborgMacUtils" --caps2ctrl status|on|off` runs the same engine
as the toggle against the connected keyboards, prints one `CAPS2CTRL_KEYBOARD` line per keyboard and a
`CAPS2CTRL_STATUS` line, and exits. It does not change the app's own auto-apply setting.

Live check on test-mac (2026-11-23): starting from Caps → Control already set in System Settings on 2 of 4
connected keyboards, `on` added it to the other two, and `off` restored the `-currentHost` global preferences byte
for byte (including System Settings' `<real>` Src values), three cycles in a row.
