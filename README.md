<p align="center">
  <img src="Resources/AppIcon.png" alt="GlowBobbin icon" width="140" />
</p>

# GlowBobbin 🪡🧵

A native macOS audio player built with **AppKit** and **AVFoundation**, with an
original built-in skin and support for classic Winamp `.wsz` skins.

## Features

- **Three-window classic layout** — Main player, Equalizer, and Playlist,
  drawn as borderless skinned windows.
- **Winamp-style docking** — windows snap into a vertical stack and move as a
  group; drag one away to undock it (learned from the earlier Tauri prototype).
- **Window shade mode** — double-click a title bar (or the shade button) to
  collapse any window to a 275×14 strip. The main shade keeps a scrolling title,
  time, and a working mini seek; the mode persists across launches.
- **Playback** (AVAudioEngine): play / pause / stop / next / prev, seek bar,
  volume + balance, live time display, `kbps` / `kHz` readout, and a scrolling
  title marquee. Click the time display to switch between elapsed and remaining
  time; slider drags show their values in the marquee. EQ / PL buttons toggle
  the equalizer and playlist windows. Right-click the main window for playback,
  visualization, skin, and window actions.
- **Jellyfin music** — connect with Quick Connect, browse a server's music libraries,
  and save selected songs, albums, folders, or libraries to GlowBobbin's Library. GlowBobbin
  requests original audio in small HTTP ranges and routes it through the same
  EQ and spectrum analyzer.
- **Spectrum analyzer** — the main-window visualizer runs a real FFT
  (Accelerate/vDSP) on a ring buffer of the live audio and draws log-spaced bars
  with peak caps that hang at the top and then accelerate away under gravity,
  the way Winamp's do, colored from the skin's `viscolor.txt` (classic green
  by default). Click it to cycle through spectrum, oscilloscope, and off.
- **Playlist** — scrollable green-on-black track list, double-click to play,
  running track count + total time. Rows show `Artist - Title` from embedded
  tags (read asynchronously), falling back to the filename. The window is
  resizable by dragging the bottom-right corner, and its size is remembered
  per skin across launches. Bottom bar offers classic ADD/REM/SEL/MISC/LIST clusters
  plus mini-transport, each opening a **skinned** popup menu drawn from the skin's
  own `pledit.bmp` tiles (the code-drawn default skin gets a matching labelled
  panel); a classic scrollbar with a draggable handle appears once the list
  outgrows the window; multi-row selection via
  click/shift/cmd; drag the selected rows up or down to reorder (with a drop
  indicator and edge auto-scroll); reordering and removal; and save/load the
  playlist to/from Extended-M3U files.
- **Import** — drag a folder or files onto the playlist, or open `.m3u` / `.m3u8`
  / `.pls` playlist files (`+ DIR` / `+ FILE` buttons and the **File** menu).
- **Functional equalizer** — 10-band graphic EQ (60 Hz … 16 kHz) + preamp driven
  by an `AVAudioUnitEQ`. Drag the sliders to shape playback in real time, watch
  the response curve update, and toggle the whole EQ with the **ON** button.
  The response line and band-slider wells render from the skin's own colors and
  geometry (any `.wsz`); fall back to procedural defaults on the built-in skin.
  **PRESETS** offers built-in curves (Rock, Pop, Jazz, Bass Boost, …) plus
  save/delete of your own; **AUTO** engages an auto-preamp that counteracts
  boosts to avoid clipping. EQ settings persist across launches.
- **Classic `.wsz` skins** — load any real Winamp 2.x skin (drag a `.wsz` onto
  any window, or **File ▸ Load Skin**). The renderer unzips the archive,
  slices the classic BMP sprite sheets, reads the bitmap font from `text.bmp`,
  and applies the playlist colors from `pledit.txt`. Animated skin cursors are
  decoded from `.cur`/`.ani` files in the archive. Missing pieces fall back
  to the default skin, so partial skins still render. The last-used skin is
  remembered and reloaded on the next launch (falling back to the default if
  the file has moved); **File ▸ Reset Skin** returns to the default.
- **Original default skin** — the stock look is drawn entirely in code, so no
  copyrighted Winamp bitmaps are bundled.

## Settings

The **Settings** menu holds the runtime knobs: analyzer/peak falloff speeds and
peak visibility (Winamp's own five steps), playlist scroll speed, and whether to
look missing album art up online. All persist across launches.

When a `.wsz` or `.wal` skin is loaded, GlowBobbin keeps a copy in
`~/Library/Application Support/GlowBobbin/Skins/` and restores that copy on the next
launch. The original skin can be moved or removed afterward.

This is enabled by default and can be changed under **Settings → Skins → Cache
Loaded Skins**. **File → Load Skin…** opens the cache directory first.

Library artwork prefers an image in the album folder (`cover`, `folder`, then
`front`, with `.jpg`, `.jpeg`, or `.png`, case-insensitive), falling back to the
alphabetically first JPG/PNG. Otherwise it reads embedded art, including native
FLAC PICTURE blocks, preferring front covers. Folder thumbnails are shared across
tracks to avoid repeatedly extracting the same art.

**Settings → Library → Save Embedded Art to Album Folder** optionally saves
embedded JPEG/PNG artwork as `cover.jpg`/`cover.png` when artwork is loaded. It is
off by default, preserves the original image bytes, and never replaces an
existing folder image. Enable it before browsing albums (or reopen GlowBobbin to
reload already-cached artwork). Read-only folders still display embedded art.


GlowBobbin registers as a handler for audio files, `.m3u`/`.pls` playlists and
`.wsz` skins, so Finder's **Open With** works once it's in `/Applications`.

## Offline Jellyfin music

Open an album in **Browse** or **Library** and click **Download**, or right-click
one or more Jellyfin songs and choose **Download**. Downloading from Browse also
saves those songs to your Library. GlowBobbin downloads original audio one song at
a time and shows progress in the sidebar. Completed originals live under
`~/Library/Application Support/GlowBobbin/JellyfinDownloads/` and survive restarts.
Playback automatically uses that local copy without contacting the server.

Albums show **Downloaded** when all their songs are available locally. A
track's Source icon shows a download mark for local copies. Use **Remove
Download** from the album's **•••** menu or a song's right-click menu to free
space while keeping Library entries. **Cancel Download** stops pending transfers
and keeps completed songs. **Settings → Remote Servers → Remove All Downloads**
removes all offline audio; clearing artwork or catalog caches does not.
Missing local copies stream normally; a local copy that cannot open is removed
and playback tries Jellyfin instead. Downloads need a valid signed-in account
and permission from the server, and are not transcoded into a smaller format.

## Jellyfin music libraries

The native music window uses one sidebar for sources and views. Choose
**My Library** for your saved collection (local files and explicitly saved remote
music), or a **Jellyfin server** for its remote catalog. Songs, Artists, and Albums
live below that source picker; remote sources also offer **All Playlists** and
**Folders**. Local playlist management is not yet available. Playing or queuing
remote music does not save it: use **Save to My Library** explicitly.
**Windows → Library…** (⌘L) and **Windows → Remote Servers…** (⌘⇧R) select
those sources in the same window. **Settings** stays at the sidebar bottom.
The collapsible **Shortcuts** sidebar section saves destinations. Open the view
you want, click **+**, and name it—for example **Favorite Albums**. A shortcut
restores the source, music collection, category, search and song sort, including
an open artist, album, server playlist, or folder. Remote shortcuts connect using
the saved account when needed, without starting playback or saving music to My
Library. If connecting fails, cached music appears where available; use the
sidebar connection icon to retry. Right-click a shortcut to rename, move it up
or down, or remove it. Missing servers show an explanation instead of opening a different source;
unavailable collections stay selected instead of switching to All Libraries.

**Settings → Remote Servers** has explicit **Connect / Disconnect** and
**Play by ID…** buttons. Disconnected servers remain selectable and are marked
**Disconnected** in the sidebar source picker. The connection icon beside the
picker connects the selected server; when green, it indicates a connected
session and can be clicked to disconnect.
**Add Server**, **Sign Out**, and cache preferences are in **Settings → Remote Servers**.
You can also give each server a **Nickname** there and click **Save Name**.
Source pickers and track labels use the remote icon and nickname, with no
Jellyfin prefix. Unnamed servers use their host and port; the full connection
address remains visible in server settings. Renaming keeps the same saved
account, credentials, and music references.
A saved server opens disconnected; click **Connect** in Remote Servers settings
when you want GlowBobbin to access its Keychain token. **Disconnect** ends the
window's current server session without deleting the saved account. Choose
**Add Server…**, paste or enter your Jellyfin address or hostname (with its port, including a Tailscale MagicDNS name), and approve the Quick Connect
code in an already signed-in Jellyfin client. Use the clipboard button beside the code to copy it; a checkmark briefly confirms the copy. The server's music libraries appear
automatically. Remote Servers has **Songs**, **Artists**, **Albums**, and **Playlists** views
that work like GlowBobbin's Library: the search field filters the current view.
Use the collection dropdown beneath the sidebar source picker to choose
**All Libraries** or one music library for Songs, Artists, and Albums. The
selection stays in place when switching between those views. My Library uses
the same sidebar position for its saved-music filter; remote Playlists and
Folders stay server-wide and hide this dropdown. The **Folders** view keeps the file
hierarchy available; open a card to browse deeper, or search recursively from
the current location. In Folders, direct subfolders appear above loose tracks.
Remote Servers keeps a separate metadata snapshot so these views can appear
quickly on later visits. It checks for recently changed items first, then
reconciles the complete catalog in the background. This does not add songs to
GlowBobbin's Library. If one Jellyfin music library fails to load, the other
libraries still refresh; the failed library is marked in the picker and keeps
showing its last saved results when available. If Jellyfin reports that a saved
library no longer exists, GlowBobbin removes its cached catalog and picker entry.
Double-click a track or choose **Play** to hear it through GlowBobbin without
saving it to the Library. Select tracks and use **Add to Playlist** beside the
filter to queue them without starting playback; pressing Return with tracks selected does the same. You can also choose **Play Now**,
**Play Next**, or **Add to Playlist** from their context menu, or drag them into the
playlist window. These actions keep the tracks as remote playlist references;
they do not save them to the Library.
If a queued track cannot open or stream, GlowBobbin logs the failure and continues
to the next track rather than stopping the playlist.
Remote track tables can be sorted by clicking a column heading. Right-click a
heading to choose from the metadata columns available for that server; column
choices and widths are remembered. The track context menu also offers **Play
Album**, **Play Artist**, and **Add Album to Playlist** when the server catalog
has loaded. These play and queue actions do not save tracks to the Library.
To add music to a playlist stored on Jellyfin, right-click a song, an artist,
an album, or a collection in Remote Servers and choose **Add to Jellyfin
Playlist…**. Pick a playlist from the connected account in the dialog. The
selected songs are added on the server without importing them into GlowBobbin's
Library or playback queue.
Open **Playlists** to see the connected account's playlists. Select one to view
its saved order. Drag a track to a new position, or select one and use **Move
Up** or **Move Down**. The track menu can remove entries after confirmation,
and can play or queue selected songs in GlowBobbin. Playlist edits are saved on
Jellyfin. GlowBobbin shows the last saved playlist list immediately, then refreshes
it from Jellyfin when connected. Saved track listings can be viewed while
disconnected; editing waits for a fresh server listing.
Choose **Add Selected Songs to Library** in Songs or **Add to Library** beside
an album heading to save music for later
streaming. Saved songs appear in GlowBobbin's Songs, Artists, and
Albums views and stream from Jellyfin when played; their audio is not downloaded.
The Library's source menu lets you show only one server's songs.
The Library offers a sortable **Songs** table, an **Artists** list with album
details and track tables, and an **Albums** cover grid with track tables; all three use GlowBobbin's local SQLite
catalog. Double-click a song, use **Add to Playlist**, or drag it into the GlowBobbin playlist.
Album actions use an **In Library** state when all tracks are saved; the **•••**
menu contains queue, server-playlist, and **Remove from Library** actions.
Removing saved Jellyfin references does not change the server's music.
Browse a
server again at any time to add more music. Added metadata is cached locally, so browsing still works when the
server is unavailable. **Sign Out** beside the server picker in Remote
Servers removes the selected server's token from
Keychain and that source's cached catalog. GlowBobbin never asks for your password.
Choosing **Add Server…** again for the same saved server reuses its
existing Keychain token. If you connect using another address for the same
Jellyfin server and account, GlowBobbin keeps one server entry and uses the new
address.

### Product direction

The playlist is the center of everyday playback. For one-off tracks, the
intended flow is to drag from the filesystem or browse/search a remote server
and play or drag straight into the playlist. Saving tracks to GlowBobbin's Library
is optional; a future Library may become a curated place for organizing music,
while Remote Servers becomes the main discovery view. This is direction for
future work, not a migration of existing saved Library entries. Local playback,
including files on SMB shares, remains a core path alongside Jellyfin streaming.

The manual **Play by ID…** button beside the track filter remains available for testing a known
item ID. Album artwork loads on demand from Jellyfin and is cached on disk by
default. Use **Settings → Remote Servers** to disable the disk cache, see its
size, or clear it. That pane also reports and clears the smaller catalog and
playlist metadata snapshots without removing saved Library items or signing
out. Automatic change
notifications and transcode fallback are still being built. A Jellyfin item whose original format Core Audio cannot
stream-decode may fail to play.

## Local library scanning

The Library shows folder scanning, tag progress (including failures), and a
persistent completion or cancellation message. **Cancel Scan** stops further
work; completed batches remain saved and **Rescan** resumes pending work.
Right-click tracks for **Rescan Song** (selected songs) or **Rescan Folder**
(all indexed tracks directly in the selected songs' folders). These commands
force a tag reread, including files already scanned, and refresh artwork caches.
They replace any current scan. Use the main **Rescan** button to discover newly
added files throughout your configured library folders.
Opening the Library does not start a scan; it shows the existing local index.
Rescan still enumerates all configured roots to discover additions and removals,
but only rereads tags for changed, failed, or pending files.

## Requirements

- macOS 13+
- Swift 6 toolchain (Xcode 16+ / command-line tools)

## Build & run

```bash
# Build and run for development
swift run

# Assemble a double-clickable app bundle (uses Resources/AppIcon.icns)
./bundle.sh release      # produces GlowBobbin.app
open GlowBobbin.app

# Regenerate the app icon artwork after tweaking tools/make_icon.swift
./tools/make_iconset.sh  # rewrites Resources/AppIcon.icns

# Package a drag-to-Applications .dmg installer
./dmg.sh                 # produces GlowBobbin-<version>.dmg
```

## Tests

```bash
swift test
```

Unit tests cover the window docking/stacking logic (`DockController`, exercised
through the `DockWindow` protocol with test doubles), the playlist model and
`.m3u`/`.pls`/folder importers, track title derivation, the equalizer presets
and persistence, the spectrum analyzer's FFT band mapping, and the `.wsz`
(zip) reader.

## Controls

| Action            | How                                              |
|-------------------|--------------------------------------------------|
| Open files        | Eject button, or **File ▸ Open Files** (⌘O)      |
| Open folder       | Playlist `+ DIR`, or **File ▸ Open Folder** (⇧⌘O)|
| Connect Jellyfin  | **Remote Servers ▸ Add Server…**                 |
| Browse servers and save songs | **Windows ▸ Remote Servers…** (⌘⇧R) |
| Play Jellyfin item| **Remote Servers ▸ Play by ID…** |
| Add to playlist   | Drag a folder / files onto the playlist window   |
| Play a track      | Double-click it in the playlist                  |
| Previous / play-pause / next | F7 / F8 / F9, including system media keys while GlowBobbin is in the background |
| Toggle remaining time | Click the main player's time display       |
| Change visualizer | Click the visualizer to cycle, or click **V** on the clutterbar to choose a mode |
| Main window menu  | Right-click the main player or click clutterbar **O** |
| Track information | Click clutterbar **I** for the current track    |
| Adjust the EQ     | Drag the preamp / band sliders; **ON** toggles it|
| EQ presets        | Click **PRESETS** — load built-ins, save/delete your own |
| Auto preamp       | Click **AUTO** (anti-clipping); or **Playback ▸ Equalizer Auto Preamp** |
| Reset the EQ      | **Playback ▸ Reset Equalizer**, or PRESETS ▸ Reset to Flat |
| Toggle Equalizer  | **Windows ▸ Equalizer** (⌘G)                     |
| Toggle Playlist   | **Windows ▸ Playlist** (⌘E)                      |
| Always on top     | **Windows ▸ Always on Top** (⌃A), or clutterbar **A**; applies to GlowBobbin windows and persists |
| Double size       | **Windows ▸ Double Size** (⌃D), or clutterbar **D**; doubles the three skinned windows |
| Load a `.wsz` skin| Drag it onto any window, or **File ▸ Load Skin** (⌘L)|
| Restore default   | **File ▸ Reset Skin** (⇧⌘L)                       |

## Architecture and development

See [Architecture](docs/ARCHITECTURE.md) for the current component map and data
flow. Contributors can start with [AGENTS.md](AGENTS.md) and the
[development guide](docs/DEVELOPMENT.md).

## License / assets

GlowBobbin's own code is released under the MIT License — see [`LICENSE`](LICENSE).

The default skin is original artwork drawn at runtime. No Nullsoft/Winamp skin
bitmaps are included — load your own `.wsz` skins to get the exact classic look.

The classic sprite coordinates and `text.bmp` font map were transcribed from the
[Webamp](https://github.com/captbaritone/webamp) project (MIT, © 2015 Jordan
Eldredge); its notice is reproduced in [`NOTICE`](NOTICE).

The Jellyfin icon is licensed separately. See the [artwork attribution](Resources/THIRD_PARTY_NOTICES.md).

### Trademark / affiliation

GlowBobbin is an independent reimplementation. It is **not** affiliated with,
endorsed by, or associated with Winamp, Nullsoft, or the current owners of the
Winamp trademark. "Winamp" is a trademark of its respective owner and is used
here only descriptively, to indicate compatibility with classic Winamp 2.x skins.
