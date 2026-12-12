# Newborg Mac Utils

One small macOS 13+ menu bar app (Swift, no third-party dependencies, no
telemetry) with four tools and a keyboard switch. Download and release notes:
<https://knybbe.github.io/newborg-labs/apple/> · Licence: [MIT](LICENSE)
· Windows counterpart: [Newborg Win Utils](https://github.com/knybbe/newborg-win-utils).


| | |
|---|---|
| **Screenshot** | Resize the focused window to exact sizes or aspect ratios (16:9, the :9 modular series, …) and copy a tight, shadow-free capture to the clipboard. Based on MacScreenshot. |
| **Window Menu** | The app's menus on the focused window's title bar, next to the traffic lights. Hover/click the pill or press **⌃⌥M**. Clean-room MIT rewrite of the MacWinMenu idea. |
| **Snap** | Hold **⇧ Shift** while dragging a window to drop it into zones. Drop on the line between zones (or a junction) to fill the combined rectangle. Zones are **exact pixel rectangles per screen model and mode** — identical monitors share layouts, and grids copy between screens with the same pixel size (scaled to fit the menu bar/Dock when needed, with Undo). **Copy Grid / Paste Grid** moves one grid through the clipboard as text — also to and from Newborg Win Utils ([format](docs/snap-grid-format.md)). Saved screens that aren't connected stay listed (*Inactive*) so their grids can still be copied. Full-screen overlay editor with linked edges, magnetic snapping to zones and windows, split/merge, equal widths/heights and numeric entry. |
| **Displays** | Zenbook Duo arrangements: **Left**, **Right**, **Tent** (both Duo screens mirror) and **Top Strip** (upper screen above the MacBook). Public Quartz Display Services transactions, 15-second Keep/Go Back confirmation, remembered per set of connected screens. |
| **Caps2Ctrl** | *Settings → General → Keyboard*: make Caps Lock work as Control on your keyboards. Uses the same per-keyboard setting as System Settings › Keyboard › Modifier Keys, keeps your other modifier mappings, and turning it off puts back what was there before. Off by default. See [docs/caps2ctrl.md](docs/caps2ctrl.md). |

Status: **v0.1.16 (preview)** — see [the plan](docs/superpowers/plans/2026-11-07-newborg-mac-utils-v0.1.md) and [spec](docs/superpowers/specs/2026-11-06-newborg-mac-utils-design.md).

## Install

1. Download `NewborgMacUtils-<version>.dmg` and its `.sha256` file from the
   [Apple Labs page](https://knybbe.github.io/newborg-labs/apple/) or this repository's
   [Releases](https://github.com/knybbe/newborg-mac-utils/releases), and compare
   `shasum -a 256 NewborgMacUtils-<version>.dmg` with the file.
2. Open the DMG and drag the app to *Applications*.
3. Releases are **not notarized** (that needs a paid Apple Developer Program membership), so on
   first launch right-click the app and choose *Open*, or use *System Settings → Privacy &
   Security → Open Anyway*.
4. Grant *Accessibility* (and *Screen Recording* for window screenshots) when asked.

### Homebrew

Homebrew installs the same DMG from the GitHub release, in addition to the direct download:

```bash
brew install --cask knybbe/tap/newborg-mac-utils
brew upgrade --cask newborg-mac-utils      # later versions
brew uninstall --cask newborg-mac-utils    # add --zap to also delete settings and logs
```

The cask lives in [knybbe/homebrew-tap](https://github.com/knybbe/homebrew-tap). The app is not
notarized, and Homebrew keeps the download quarantine (`--no-quarantine` no longer exists), so the
first launch is blocked exactly as with the DMG: allow it once with *System Settings → Privacy &
Security → Open Anyway*, or right-click the app and choose *Open*. The cask does not remove the
quarantine. After each release, `scripts/bump-cask.sh <version>` updates the cask (see
[docs/homebrew.md](docs/homebrew.md)).

Uninstall by moving the app to the Trash; settings are under
`~/Library/Application Support/Newborg Mac Utils/` (see *Data* below) and can be deleted by hand.

## Build

```bash
swift test                 # unit tests (geometry, layouts, selection, editing, identity, planner, updater, …)
scripts/build-app.sh       # build/Newborg Mac Utils.app (ad-hoc signed for local testing)
scripts/build-app.sh --dmg # + build/NewborgMacUtils-<version>.dmg and .sha256
# Default: stable local self-signed identity (scripts/ensure-local-signing-identity.sh)
# so Accessibility grants survive rebuilds. Private keychain under
# ~/Library/Application Support/Newborg Mac Utils/ — never commit it.
SIGN_IDENTITY="Developer ID Application: …" scripts/build-app.sh --dmg   # notarized release
```

`NewborgMacUtils --render-previews <dir>` renders the popover, settings, onboarding and Snap editor to PNGs offscreen for design review (starts no modules; the Snap grid-transfer previews `snap-layouts-inactive-*.png` / `snap-paste-confirm-*.png` use a seeded temp store, never your layouts).

`NewborgMacUtils --selftest-gridtransfer` runs the Snap grid transfer end to end without UI (temp state dir, or `$NEWBORG_STATE_DIR`; one round trip through the general clipboard, restored afterwards) and prints PASS/FAIL lines; exit code 0/1.

Nothing is installed, no permissions are reset and quarantine is never stripped by these scripts. CI runs only on the self-hosted `kny-mac` runner and respects the electricity price guard.

## Permissions

* **Accessibility** — move/resize windows, read app menus (Window Menu, Snap, Screenshot resize).
* **Screen Recording** — only for window screenshots.

Newborg asks only when you press *Allow…*; macOS grants them in System Settings. Caps2Ctrl needs no permission (it reads keyboards from the IORegistry, not through Input Monitoring).

## Data

`~/Library/Application Support/Newborg Mac Utils/` — `settings.json`, `layouts.json`, `display-catalog.json` (remembered screen names for Snap), `display-profiles.json`. Atomic writes with a `.bak` last-known-good copy; corrupt files are never overwritten silently. Caps2Ctrl remembers each keyboard's original Caps Lock mapping in the app's own defaults (`defaults read fi.iki.kny.NewborgMacUtils caps2ctrl.stash`); the mapping itself is the system's `-currentHost` preference. No telemetry, no automatic update checks (*About & Updates → Check for Updates* reads `https://knybbe.github.io/newborg-labs/apple/newborg-mac-utils/version.json`).

`~/Library/Logs/NewborgMacUtils/` — local crash and hang reports only (copies of this app's system crash/hang reports from `~/Library/Logs/DiagnosticReports`, main-thread hangs over 2 s, uncaught exceptions, `last-signal.log`); newest 30 files, at most 5 MB. Nothing is sent anywhere. *About & Updates → Open Logs Folder* opens it. Hook recoveries are logged to the unified log: `log show --last 1d --predicate 'subsystem == "fi.iki.kny.NewborgMacUtils"'`.

Developer flags: `--perf-probe [seconds]` prints launch-to-ready, idle CPU and memory, then quits; `--simulate-hang <seconds>` blocks the main thread once to exercise the hang watchdog; `--show-settings [--settings-tab about] [--appearance light|dark] [--shot path]` screenshots Settings.

## Licence

MIT — see [LICENSE](LICENSE). Screenshot model code is reused from MacScreenshot (MIT, same author); details in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). No third-party dependencies.

Copyright © 2026 Kim Nyberg.
