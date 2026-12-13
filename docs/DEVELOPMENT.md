# Development and visual QA

This page holds repeatable development procedures and environment hooks. See
[AGENTS.md](../AGENTS.md) for the short working contract and
[Architecture](ARCHITECTURE.md) for the system map.

## Render and capture the UI

There are **two** ways to inspect the UI. Prefer the render hook for quick
per-view checks; use screen capture when you need the real composited app
(window shadows, actual on-screen layout, restore-on-launch behavior, etc.).

### 1. Offscreen render hook (fast, no display needed)

Env-gated hooks in `AppDelegate.applicationDidFinishLaunching` render each
window's `NSView` to a PNG and quit. Use them, then `view` the PNGs.

```bash
# Render main/equalizer/playlist PNGs into <dir>, then the process exits.
render_dir=$(mktemp -d)
GLOWBOBBIN_RENDER="$render_dir" ./.build/debug/GlowBobbin
```

Compose with these (most are render-only; skin and double-size overrides also
work for live preview):

| Env var | Effect |
|---|---|
| `GLOWBOBBIN_SKIN=<path.wsz>` | Load a real classic skin first (does *not* persist) |
| `GLOWBOBBIN_SAMPLE=<n>` | Fill the playlist with n fake tracks (useful for scrolling checks) |
| `GLOWBOBBIN_LOAD=<audiofile>` | Load a real file (populates title / kbps / kHz / duration) |
| `GLOWBOBBIN_VIS_PREVIEW=1` | Feed a synthetic spectrum so the analyzer draws |
| `GLOWBOBBIN_VIS_MODE=oscilloscope\|off` | Select a visualizer mode for the render hook |
| `GLOWBOBBIN_TIME_REMAINING=1` | Show a remaining-time countdown in the render hook |
| `GLOWBOBBIN_SLIDER_PREVIEW=volume\|balance\|seek` | Show the transient LCD text for a slider |
| `GLOWBOBBIN_EQ_PREVIEW="g0,...,g9"` | Set the 10 band gains (dB) |
| `GLOWBOBBIN_SHADE=1` | Collapse all three windows to shade strips |
| `GLOWBOBBIN_DROP_PREVIEW="0,1@3"` | Select playlist rows and park the drag-reorder drop indicator at an insertion point |
| `GLOWBOBBIN_MENU_PREVIEW="rem@1"` | Open a skinned bottom-bar menu (`add`/`rem`/`sel`/`misc`/`list`) with an item highlighted |
| `GLOWBOBBIN_SCROLL=<row>` | Park the playlist scroll position |
| `GLOWBOBBIN_CLUTTER_PREVIEW=o\|a\|i\|d\|v` | Render a pressed clutterbar button |
| `GLOWBOBBIN_DOUBLE_PREVIEW=1` | Render skinned windows at double size without changing the saved preference |

Open and render the native Settings window with `GLOWBOBBIN_OPEN_SETTINGS=1`,
`GLOWBOBBIN_SETTINGS_TAB="Remote Servers"`, and
`GLOWBOBBIN_SETTINGS_RENDER=/tmp/glowbobbin-settings.png`.

For Remote Servers sample renders, set `GLOWBOBBIN_REMOTE_FAILED_LIBRARY` to a
sample library name such as `My Creations` to mark that library failed. Combine
it with the same `GLOWBOBBIN_REMOTE_LIBRARY` value to preview the selected-library
warning and cached-results status.

The PNGs are 275px-ish wide — upscale for inspection: `sips -Z 560 in.png --out out.png`.
**When you add a visible element, extend a preview hook so it can be rendered
offscreen.** Keep these hooks around; they are a fast QA loop.

`GLOWBOBBIN_MAIN_MENU_PREVIEW=1` opens the main player's context menu after launch
for a live screen capture; menus are not included in the offscreen view PNGs.
`GLOWBOBBIN_QUICK_CONNECT_PREVIEW=123456` opens the Quick Connect code dialog
without contacting a server, for live capture with either skin.

### 2. Live screen capture

macOS Screen Recording permission lets `screencapture` capture the running app:

```bash
./bundle.sh release && open ./GlowBobbin.app
sleep 4
screencapture -x /tmp/live.png
sips -Z 900 /tmp/live.png --out /tmp/live_small.png   # then view it
```

Use this to verify launch-time behavior the render hook can't show — e.g. the
remembered-skin restore reads real `UserDefaults`. Seed prod defaults with
`defaults write io.github.elav000.glowbobbin <key> <val>` before launching, and clean up
with `defaults delete io.github.elav000.glowbobbin` after. Always `kill <PID>` the app
when done (find it: `ps aux | grep GlowBobbin.app | grep -v grep`).

Use a local `.wsz` for compatibility checks and the built-in skin for public screenshots.

## Visual regression checks

When a change touches drawing/layout, unit tests (pure logic only here) won't
catch a visual regression. Before calling it done:
- **Render BOTH skins.** The coded default skin lacks sprites the classic
  `.wsz` skin has, so bugs hide skin-specifically (the duplicate-buttons bug was
  invisible on the default skin). Seed `defaults write io.github.elav000.glowbobbin
  glowbobbin.skin.lastPath -string /path/to/test.wsz` (or use the
  `GLOWBOBBIN_SKIN` render-hook var) and screencapture the classic skin too.
  If a saved skin is present, force a coded-default render with
  `GLOWBOBBIN_SKIN=/tmp/no-such-glowbobbin-skin.wsz`; the invalid override skips
  saved-skin restore without changing the user's preference.
- **Look at what's *next to* the change, not just the new feature.** Resize
  regressed the close button and bottom bar — elements adjacent to, but not part
  of, the resize code.
- The `GLOWBOBBIN_RENDER` hook renders each window offscreen to PNG; committing
  reference PNGs and diffing against them in `swift test` would give an
  automated drawing-regression net (not yet built — worth doing).

## Local environment gotchas

- **`NSGraphicsContext(bitmapImageRep:)` returns nil headless.** For offline
  image generation (app icon, DMG background, synthetic test skin) use a
  `CGContext` with a flip transform, then `NSBitmapImageRep(cgImage:)`.
  See `tools/make_icon.swift`, `tools/make_dmg_background.swift`.
- `dmg.sh` uses Finder automation to style the installer window.
- **Finder caches a DMG window's appearance by volume name.** Reusing a volume
  name can show an older layout. Use a fresh volume name to check styling.

- If the Command Line Tools lack `XCTest.swiftmodule`, run tests with the full
  Xcode developer directory.
- File Provider metadata can make `codesign` reject the generated
  `.build/out/Products/Debug/GlowBobbinTests.xctest` bundle. Run tests with
  `swift test --scratch-path /tmp/glowbobbin-swift-test` to build outside the
  synced folder. The generated app can also reacquire `com.apple.FinderInfo`
  after signing; `dmg.sh` verifies the staged copy outside the synced folder.

## Test assets

Generate audio locally, then clean up `/tmp`:

```bash
say -o /tmp/x.aiff "some words"
afconvert /tmp/x.aiff -d LEI16@44100 -c 2 /tmp/x.wav      # normalize first
afconvert -f m4af -d aac -b 128000 /tmp/x.wav /tmp/x.m4a  # compressed w/ bitrate
```

Set `Artist`/`Title` tags via `AVAssetExportSession.metadata` if you need to test
metadata-derived titles. ZIP tests shell out to `/usr/bin/zip` (fine on macOS;
use `-0` to force STORED, default for DEFLATE).

## Verify-before-commit loop

1. `swift build`
2. targeted render (env hooks) and/or `swift test`
3. `./bundle.sh release`
4. If UI changed, render default and classic skins into separate temporary
   directories and inspect them. EQ persists to `UserDefaults`, so force a flat
   capture with
   `GLOWBOBBIN_EQ_PREVIEW="0,0,0,0,0,0,0,0,0,0"` when comparing layouts.

## Bundle signing and Jellyfin QA

Use the bundled executable for local-network Jellyfin checks. The bare SwiftPM
executable can behave differently under macOS local-network permissions. Run
`./bundle.sh release` first, then use the bundled executable or open the app.
`bundle.sh` signs the finished app after writing `Info.plist`; check the result
with `codesign -dv GlowBobbin.app` if network or Keychain behavior changes.

`bundle.sh` uses a local GlowBobbin Development signing identity when available.
Its stable certificate requirement avoids a fresh
Keychain approval on every rebuild. `GLOWBOBBIN_SIGNING_MODE=adhoc` opts out. The
first certificate-signed build can still require one approval. Do not add a
system trust setting for this local certificate; it is unnecessary for the
stable Keychain requirement.

For live GUI inspection, keep the screen awake and unlocked. `screencapture`
returns a black frame on a sleeping display and captures the login screen if
locked. The render hooks below avoid that dependency.

### Library preview hooks

Use `GLOWBOBBIN_OPEN_SEARCH=1` to open the Library. Compose with
`GLOWBOBBIN_SEARCH_QUERY=<text>`, `GLOWBOBBIN_LIBRARY_SOURCE=local|<source>`,
`GLOWBOBBIN_LIBRARY_VIEW=artists|albums`, `GLOWBOBBIN_LIBRARY_ARTIST=<name>`,
`GLOWBOBBIN_LIBRARY_ALBUM=<name>`, and `GLOWBOBBIN_LIBRARY_RENDER=/tmp/library.png`.
`GLOWBOBBIN_LIBRARY_RENDER_DELAY=<seconds>` allows asynchronous artwork to arrive.
Library, remote, and settings render hooks capture the shared music workspace,
including its sidebar. Settings → Remote Servers holds Connect/Disconnect and Play by ID buttons, account and cache controls. Disconnected sidebar sources remain selectable and labeled Disconnected; the adjacent connection icon connects or disconnects the selected source.
`GLOWBOBBIN_SCAN_PREVIEW=indexing|tags|complete|cancelled` exercises status UI;
`GLOWBOBBIN_LIBRARY_TRACK_PREVIEW=0` and `GLOWBOBBIN_LIBRARY_DETAIL_SCROLL=160`
help inspect detail-table clipping.

For a repeatable performance probe, back up the live SQLite database to a
temporary file (the test may run schema setup, so never point it at the live
file), then run the opt-in test:

```bash
sqlite3 "$HOME/Library/Application Support/GlowBobbin/library.sqlite" \
  '.backup /tmp/glowbobbin-library-bench.sqlite'
GLOWBOBBIN_LIBRARY_BENCH_DB=/tmp/glowbobbin-library-bench.sqlite \
  swift test --filter LibraryPerformanceProbeTests
```

The probe prints full browse and gallery grouping times without asserting a
machine-dependent millisecond target. Remove the temporary backup afterward.

For a sidebar Shortcuts render, combine `GLOWBOBBIN_SHORTCUT_SAMPLE=1` with
`GLOWBOBBIN_REMOTE_SAMPLE=1` and `GLOWBOBBIN_REMOTE_RENDER`. This inserts disposable
example views when the saved list is empty without writing them to defaults.

### Remote preview and probe hooks

Use the bundled executable with `GLOWBOBBIN_OPEN_REMOTE=1` and
`GLOWBOBBIN_REMOTE_RENDER=/tmp/remote.png`. Compose with
`GLOWBOBBIN_REMOTE_VIEW=songs|artists|albums|playlists|folders`,
`GLOWBOBBIN_REMOTE_SAMPLE=1`, `GLOWBOBBIN_REMOTE_QUERY=<term>`,
`GLOWBOBBIN_REMOTE_LIBRARY=<name>`, `GLOWBOBBIN_REMOTE_ARTIST=<name>`,
`GLOWBOBBIN_REMOTE_ALBUM=<name>`, `GLOWBOBBIN_REMOTE_PREVIEW_DEPTH=1|2`,
`GLOWBOBBIN_REMOTE_SELECTED_ROW=0`, `GLOWBOBBIN_REMOTE_WIDTH=660`,
`GLOWBOBBIN_REMOTE_HEIGHT=440`, and `GLOWBOBBIN_REMOTE_RENDER_DELAY=<seconds>`.
The selected-row hook works with sample Songs to preview enabled actions.
Sample rendering uses a disposable source when no saved server exists. A saved
server renders disconnected until Connect is clicked beside the server picker.
The live catalog may take roughly 40 seconds to load without a warm cache.

The bundle also supports `GLOWBOBBIN_JELLYFIN_CATALOG_PROBE=1`,
`GLOWBOBBIN_JELLYFIN_BROWSE_PROBE=1`, `GLOWBOBBIN_JELLYFIN_PLAYLIST_PROBE=1`,
`GLOWBOBBIN_JELLYFIN_SEARCH_PROBE=<term>`,
`GLOWBOBBIN_JELLYFIN_MUSIC_SEARCH_PROBE=<term>`, and
`GLOWBOBBIN_JELLYFIN_DNS_PROBE=<hostname:port>`. These print counts or
reachability without printing tokens. `GLOWBOBBIN_JELLYFIN_ITEM=<item-id>` plays
from the last connected source. For an automated Quick Connect probe, supply
`GLOWBOBBIN_JELLYFIN_SERVER`, `GLOWBOBBIN_JELLYFIN_ITEM`,
`GLOWBOBBIN_JELLYFIN_SECRET_FILE`, and `GLOWBOBBIN_JELLYFIN_DEVICE_ID` together.

`GLOWBOBBIN_JELLYFIN_DOWNLOAD_PROBE=1` on the signed bundle downloads the shortest
positive-duration track in the saved catalog into a temporary store, validates
local audio, removes it, and prints only byte counts/results. It never imports
into the live Library. `GLOWBOBBIN_REMOTE_DOWNLOAD_PREVIEW=Downloaded` (or
`Downloading…`) with the sample album render previews offline action states.
