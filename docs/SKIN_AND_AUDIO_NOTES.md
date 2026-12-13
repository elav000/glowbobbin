# Skin, window, and audio implementation notes

These are detailed constraints and prior bug findings. Read the relevant section
when changing a skin, skinned window, playlist, equalizer, or audio path.
The system map is in [Architecture](ARCHITECTURE.md); QA hooks are in
[Development](DEVELOPMENT.md).

## Where sprite coordinates come from

Every classic sprite rect and the `text.bmp` font map are transcribed from
Webamp's `packages/webamp/js/skinSprites.ts` (github.com/captbaritone/webamp).
Fetch it raw when you need a new rect; don't guess pixel offsets.

## Adding a skin sprite (do all five, in order)

1. `Skin/WinampSprites.swift` — add the crop rect (Webamp coords).
2. `Skin/Skin.swift` — add a `SpriteID` case.
3. `Skin/WSZSkin.swift` — map the `SpriteID` to the crop.
4. `Skin/DefaultSkin.swift` — draw a procedural fallback, **or** return `nil` if
   the default skin bakes that element into its `main`/`eqMain` background.
5. `Skin/Layout.swift` — add the on-window rect; the view draws
   `skin.image(id)?.draw(in: rect)`.

Fallback chain: `WSZSkin` returns `nil` → it falls back to `DefaultSkin`;
`DefaultSkin` returns `nil` → the view draws nothing. That `nil` path is how
"the value is already painted into the background bitmap" is expressed.

## Classic-skin EQ fidelity

- EQ line colors come from a **vertical** 1×19 strip in eqmain.bmp at x=115, y=294…312 on the decoded top-down image (Winamp `EQ_GRAPH_LINE_COLORS`; read via a blit to an RGBA8 sRGB context, never colorAt; the CGContext buffer is top-down so visual rows are used directly — do NOT reintroduce a height-1 flip). The bitmap strip runs top(+12 dB)→bottom(−12 dB); the reader returns it **bottom→top** so `eqLineColors[0]` = curve bottom (−12 dB) … `[18]` = top (+12 dB), matching EQGraphColors and DefaultSkin. This is NOT a horizontal row — a horizontal read hits solid-color UI regions (e.g. Classified's cyan) and the line goes wrong-colored. See Skin.eqLineColors / EQLineColorReader.
- The EQ **graph curve** is a direct port of Webamp (`EqualizerWindow/EqGraph.tsx` + `spline.js`), NOT a straight-segment polyline. `EQSpline.interpolate` is a natural cubic spline through the 10 band points at xs `0,12,…,108` (12px apart); the canvas is 113×19 at on-screen (86,17) with a 2px left pad; y=0 = top = +12 dB. Draw it one 1px column at a time, filling each pixel-row with `eqLineColors[18 - row]` so the curve is colored by its **vertical position** (steep parts show a color gradient), never a single per-segment color. The horizontal **preamp reference line** is `EQ_PREAMP_LINE` (solid color at eqmain (0,314)); exposed as `Skin.eqPreampLineColor` (WSZSkin reads it in the same eqmain blit as the line colors; DefaultSkin = light steel-blue). See EQView.drawGraph / EQSpline.
- Band **slider** value→sprite mapping matches Webamp exactly: `frame = round(normalized*27)`, sheet cell `(frame%14)*15 + 13, (frame/14)*65 + 164`, crop 14×63. Frames are a green(−12)→red(+12) gradient; do NOT "fill from bottom" — each frame is a full solid-color bar. See WinampSprites.eqSliderBackground.
- Non-rectangular window shapes come from `region.txt` in a `.wsz`
  (`RegionParser` → `Skin.regionPolygons(section)` → `RegionPath.path` builds a
  winding-normalized non-zero-fill `CGPath` = the UNION of polygons). Sections:
  `[Normal]`/`[WindowShade]` (main), `[Equalizer]`/`[EqualizerWS]` (eq) — no
  playlist section. Coords are base 275×116, top-left origin = the flipped
  views' space (no y-flip). Real WSZ skins ship CRLF line endings; the parser
  splits via `components(separatedBy: .newlines)` (not a Character split, since
  Swift treats `\r\n` as one grapheme) — this was a real bug. `SkinDragView.clipToRegion()` clips `draw(_:)` (call
  it FIRST); `hitTest` rejects points outside the path (uses `CGPath.contains
  using: .winding`, NOT NSBezierPath.contains which has an ambiguous rule).
  `AppDelegate.applyRegions()` re-applies on skin change and shade toggle (shade
  update must precede the displaying `setFrame`). nil polygons = full rectangle.
  Union is non-zero, NEVER even-odd (even-odd rings nested rectangles).
- Skin cursors: `.cur` files in a `.wsz` are Windows Animated Cursors
  (RIFF/ACON). `CURDecoder` (8bpp DIB + 1bpp MSB-first AND mask, bottom-up,
  hotspot NOT y-flipped) → `ANIDecoder` (RIFF walk `payload+size+(size&1)`;
  frames kept in ORIGINAL slots; `seq `/`rate` optional; jiffy=1/60s) →
  `AnimatedCursor` (NSCursor timeline). `Skin.cursor(CursorName)` decodes+caches
  (nil = system arrow). `CursorRegion.name(at:window:size:shaded:)` is the pure
  Webamp-`cursorSelectors` map (24 used cursors; `volbar/wsclose/wswinbut/wsmin`
  are dead aliases; `volbal` = volume+balance; EQ-shade whole window = eqtitle;
  smallest-rect-first). `CursorController` polls the pointer and animates via
  `NSCursor.set()` with injected clock/timer/set seams; do NOT set() on
  mouseMoved/cursorUpdate. `mainmenu` and `mmenu` are titlebar option-menu
  cursors in Webamp's selector map, not the clutterbar O button; they remain
  unmapped here.
- The main clutterbar's background and selected letter crops are in
  `titlebar.bmp` (Webamp `skinSprites.ts`), positioned at `(10,22)` in the main
  window using Webamp's `main-window.css` button offsets. Add new sprite paths
  through `WinampSprites`/`SpriteID`/`WSZSkin`/`DefaultSkin`/`Layout` as usual.
  O opens the main context menu, A toggles app-wide floating windows, I shows
  current-track information, D toggles double-size mode, and V opens
  visualization modes. `GLOWBOBBIN_CLUTTER_PREVIEW=o|a|i|d|v` alongside
  `GLOWBOBBIN_RENDER` renders a pressed letter for visual QA.
- **Double size** keeps the skinned views' `bounds` in Winamp logical pixels
  while `SkinWindow.frame`/content size becomes 2× in screen points. AppKit
  scales drawing and inverse-scales event conversion, so control hit rects,
  `region.txt` paths, cursor regions, and playlist row geometry stay logical.
  Always use `SkinWindow.setLogicalSize` when changing a window's dimensions
  (including shade and per-skin playlist restore); it preserves the top-left
  corner, resets logical bounds after AppKit resizes the view, and invalidates
  the shaped shadow. Sprite drawing uses `.none` interpolation for crisp pixels.
  `PlaylistView` divides physical mouse drag deltas by `displayScale` before
  snapping, and `PlaylistSizeStore` persists logical sizes in both modes.
  `DockController.restackDocked` retains detached companions when the scale
  changes; snap distance itself scales to 30 screen points at 2×.
  `GLOWBOBBIN_DOUBLE_PREVIEW=1` forces double size for live/offscreen QA without
  changing the saved preference; compose with `GLOWBOBBIN_RENDER` and optionally
  `GLOWBOBBIN_SHADE=1` to check strip sizes.
- EQ band-slider wells are 14px (15px pitch; the 15th column is an inter-frame boundary — bright on some skins).
- Classic `main.bmp` files can include a seek thumb painted at zero (the
  Classified skin does). Draw the clean 248×10 track from `posbar.bmp` over
  `Layout.posBar` before drawing the moving thumb. DefaultSkin returns nil
  for this sprite because its main background already has a clean track.
- Playlist size is stored per skin (PlaylistSizeStore keyed by PlaylistSkinKey; re-applied in the applySkin funnel).

## Visualizer conventions

- Visualizer mode lives in `VisSettings` and is persisted alongside falloff
  settings. Its decoder supplies `.spectrum` when loading older saved JSON,
  which has no `mode` key. The oscilloscope reuses the analyzer's PCM snapshot
  on the UI thread; never take an extra blocking ring lock in `draw(_:)` or the
  audio tap. Main-window time mode is separate (`TimeDisplayStore`) and is also
  used by the shade readout. `numbers.bmp` stores a 5×1 minus sign at (20,6),
  while `nums_ex.bmp` stores a 9×13 one at (99,0); draw either at native size.
- The main player's right-click menu is built on demand in `AppDelegate`, so
  checkmarks and Play/Pause labels reflect current state. The live menu preview
  hook needs an awake, unlocked display; screen capture returns black otherwise.

- The analyzer peak cap falls under **gravity, not a constant rate** — that's
  what produces the classic "hang then drop". Winamp keeps the peak in 1/256ths
  of a pixel over the 16px vis area, starting at velocity 3 and multiplying by
  the gravity every frame; `PeakEnvelope` expresses both in normalized 0...1
  height. Any bar at or above the cap re-arms it, so each fresh hit hangs again.
  A linear falloff looks obviously wrong — don't "simplify" it.
- Falloff speeds are Winamp's own five steps and are user-tweakable at runtime
  from the **Visualization** menu (`FalloffSpeed`): bar falloff 3/6/12/16/32 in
  1/16 px per frame and peak gravity 1.05/1.1/1.2/1.4/1.6. Defaults match a
  fresh Winamp install (bar=12 "moderate", peak=1.1 "slow"), which is also what
  felt right in practice. `VisSettingsStore` persists them and is injectable
  like EQStore. Bars use Winamp's **linear** falloff (`max(level,
  bar - step)`), not exponential smoothing, because the peak logic compares
  against the fallen bar value.
- The EQ response curve has its own skinned backdrop, `EQ_GRAPH_BACKGROUND`
  (`eqmain.bmp` 0,294,113,19), which must be blitted at (86,17) *before* the
  curve. Skins put real artwork there (the Windows XP skin has a dotted grid
  over a slice of its wordmark); without it the EQ looks unskinned even though
  the window background is correct.

## Realtime audio rules

- **Never block the render thread.** The mixer tap runs on it, so
  `SpectrumAnalyzer.write` uses `ringLock.try()` and drops the frame when
  contended. A blocking `lock()` there caused audible dropouts during library
  scans, because the main thread holds the same lock 40x/sec and a busy system
  delays it. A skipped visualizer frame is invisible; a missed audio deadline is
  not.
- `AVAudioFile(forReading:)` can spend minutes probing a large compressed file
  on an SMB mount. `AudioEngine.prepareLoad` performs that work on its dedicated
  serial queue (never Swift's cooperative task pool); only the prepared-file
  engine mutation returns to main. Superseded opens are not cancellable, so
  `PlayerController` generation-checks their completions and retains the latest
  Play/Stop intent.

## Playlist window conventions

- The playlist window is resizable from its bottom-right grip. Sizes snap to the
  authentic Winamp grid — width in 25px steps (min 275), height in 29px steps
  (min 116); the default 232 sits on-grid (116 + 4*29). Resize keeps the
  top-left corner fixed. The playlist is always the bottom window in the dock
  stack, so resizing it never moves its siblings. `PlaylistGeometry` holds the
  pure snap/clamp; `PlaylistSizeStore.defaults` is injectable like EQStore/SkinStore.
  `AppDelegate.playlistFullHeight` tracks the non-shaded height so un-shading
  restores the resized height, not the default.
- Anything positioned relative to the right/bottom edge must be computed from
  `bounds` (see `Layout.playlistCloseButton(width:)`), never a fixed constant —
  a resizable window broke the hard-coded x=264 close button. Extract such
  edge-relative math into a pure `Layout`/geometry function so it gets a unit
  test.
- The playlist bottom bar is ADD/REM/SEL/MISC/LIST clusters + a mini-transport.
  Rects are per-skin via PlaylistBottomBarLayout. The **classic** cluster rects
  come from Webamp's `playlist-window.css`, not from eyeballing: each is 22x18
  at `bottom: 12px` inside the 38px bar (so `bottomRect.minY + 8`) at x =
  14/43/72/101, and LIST is 22 wide at `right: 22`. They were previously 3px
  left and 10px low, which made the popup menus hang below where Winamp puts
  them — the menu hangs off the button, so the button rect is what sets the
  menu's height. Selection is view-local (PlaylistSelection); reorder/removal
  ops on Playlist keep the current track by reference identity (=== ), never by
  URL (duplicate URLs are legal).
- The cluster menus are **skinned**, not NSMenu: `pledit.bmp` holds a 3px accent
  bar per menu plus 22x18 item tiles (highlighted variant is +23px in x). The
  stack grows *upward* from the button and its bottom tile covers the button
  itself, so a plain click must only open the menu — activating on the first
  mouse-up would fire the bottom item. `PlaylistMenuGeometry` is the pure
  geometry; `PlaylistMenuKind.items` is the on-screen order, which for REM is
  *not* the tiles' order in the bitmap. Metrics follow **sprite availability**,
  not `isClassicSkin`: a partial `.wsz` without menu tiles falls back to the
  code-drawn labelled panel, which needs the wider geometry. SORT LIST still
  opens a native NSMenu (Winamp/Webamp do the same for sort options).
- Classic sprite menus have **no disabled state**, so destructive ops must guard
  themselves in the model — `Playlist.crop(to:)` no-ops on an empty selection
  rather than wiping the list (it used to rely on the NSMenu item being greyed).
- The scrollbar handle is 8x18 (`pledit.bmp` at 52,53 / 61,53 selected) riding a
  track that spans the body — Webamp sizes it `playlistHeight - 58`, which is
  exactly `bounds.height - titleHeight - bottomHeight`. It sits 7px in from the
  right edge and is hidden entirely when every track already fits. Note the
  playlist's **right** tile is 20px while the left is 12 (`playlistRightBorder`),
  so the track list stops clear of the scrollbar.
- Rows drag to reorder. A press only *arms* the drag; it becomes a reorder once
  the pointer clears a 3px threshold, so plain clicks still select and the press
  never starts a window drag. A plain click on an already-selected row defers
  collapsing the selection to mouse-up, which is what keeps a multi-row group
  draggable. The drop indicator snaps to row *boundaries*
  (`PlaylistGeometry.dropIndex`) and edge auto-scroll
  (`PlaylistGeometry.autoScrollStep`) runs on a timer added to `.common` run-loop
  modes — a plain `scheduledTimer` never fires during AppKit's `.eventTracking`
  drag loop. `Playlist.move(indices:to:)` takes an NSTableView-style insertion
  point in pre-move coordinates and no-ops when the drop wouldn't change order.

## Window behavior

- Borderless windows need `acceptsFirstMouse` so the first click on an inactive
  window can activate a control or start a drag.
- `DockController.stackAll()` is visibility-aware: order windows front before
  stacking, and restack after showing, hiding, or closing a docked window.
- Always on top is one app-wide `AlwaysOnTopStore` setting. Apply window levels
  to lazily created windows before display, and restack docked windows after
  changing levels.

## Skin cache

- `SkinStore.cache(data:originalURL:)` copies successfully loaded `.wsz`/`.wal`
  bytes into `Application Support/GlowBobbin/Skins` using the original filename.
  `restoreSavedSkin()` calls `loadSkin(... remember: true)` so old path-based
  preferences migrate to the cache. Playlist skin keys continue using the
  original URL filename, not the cache path.
- `SkinStore.cacheLoadedSkins` defaults true but is an explicit UserDefaults
  setting. File ▸ Load Skin… starts in the cache directory so cached archives
  are easy to find.
