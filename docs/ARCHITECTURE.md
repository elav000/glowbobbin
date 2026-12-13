# Architecture

GlowBobbin is a macOS AppKit application built with SwiftPM. Its three classic
windows share a logical Winamp coordinate system. `MusicWorkspaceWindowController`
hosts saved Library, remote catalog, and Settings content in one native window;
its sidebar selects the collection/server and Songs, Artists, Albums, remote
Playlists, or Folders.
existing controllers retain their data and actions. `AppDelegate` connects the components and
owns window and menu lifecycles.

## Component map

| Area | Main code | Responsibility |
| --- | --- | --- |
| App shell | `AppDelegate.swift`, `Windows/` | Menus, window creation, docking, scaling, skin changes, and application actions |
| Skin renderer | `Skin/`, `Views/MainPlayerView.swift`, `Views/EQView.swift`, `Views/PlaylistView.swift` | Sprite lookup, drawing, hit geometry, cursors, and classic skin compatibility |
| Local playback | `Audio/`, `Playlist/` | Playback graph, transport, equalizer, visualizer, queue, and playlist import/export |
| Local Library | `Library/` | SQLite index, filesystem scan, metadata/artwork, Library windows, and saved remote items |
| Jellyfin | `Jellyfin/` | Server authentication, browsing, catalog cache, image requests, and HTTP streaming |
| Dormant search prototype | `Search/` | Earlier search abstractions retained in code; the Library browser is the active UI |

## Playback and queue identities

The playlist is the playback queue. A local track refers to a file URL. A
Jellyfin track refers to `TrackReference.jellyfin(sourceID:itemID:)`; its token
and stream URL are never embedded in the queue reference. Extended M3U stores
remote references as `glowbobbin-jellyfin://<source>/<item>`.

`PlayerController` coordinates the queue and transport. Local files are prepared
away from the main thread because opening a compressed file on SMB can stall.
Playback failures advance to the next queued track when playback was requested;
a bounded failed-track pass prevents endless retry loops with repeat or shuffle.
Jellyfin audio is fetched in bounded HTTP ranges and decoded into PCM before
entering the existing playback/EQ/mixer path. The audio render thread must not
wait on filesystem, network, or visualizer locks.

## Library and remote catalog

The local Library is a SQLite/FTS5 database at Application Support, with a
serialized writer and a separate read-only connection. A background scanner
indexes configured roots and reads tags; it preserves entries for unavailable
network roots. Songs, Artists, and Albums project from the same `LibraryRow`
model. Saved Jellyfin items can appear alongside local files, but remote rows
retain source/item identity and do not pretend to have file paths.
`LibraryBrowseLoader` serializes browse queries and gallery grouping off the
AppKit thread. Source selection is applied in the database query before rows
are hydrated; the window applies only the newest completed snapshot.

Remote Servers has three data paths:

1. **Songs, Artists, Albums:** `JellyfinCatalogCache` stores a per-account
   metadata snapshot separately from Library SQLite. Opening or switching a
   server shows that snapshot, checks recently changed items, and reconciles a
   full catalog in the background. The library filter is based on the music
   library that supplied each catalog item. Reopening a stale server view
   starts another background reconciliation while keeping its visible rows.
   Each server library reconciles independently, so one failed Jellyfin view
   retains its saved rows without discarding fresh results from other views.
2. **Libraries:** live navigation and recursive search under the current
   Jellyfin parent. It can show folders, albums, artists, and loose tracks in
   one location.
3. **Playlists:** a per-account metadata snapshot shows the last known list and
   order immediately; connected browsing refreshes both from Jellyfin. Reorder
   operations use `PlaylistItemId`, which remains distinct for duplicate songs,
   and reload the server order after a successful edit.

Jellyfin artwork is requested at the display size and cached separately under
Application Support. Its disk key is derived from the source, item ID, image
tag, and width, so catalog snapshots do not contain local cache paths and a new
server image tag causes a fresh fetch. Users can disable or clear this disk
cache in Settings; decoded images remain memory-cached for the running session.
The same Settings pane reports and clears the catalog and playlist snapshots as
a separate metadata cache; clearing it does not alter Keychain credentials or
remote items explicitly saved in Library SQLite.

Playing, queuing, or dragging a remote result uses its remote queue reference
without saving it to the local Library. Explicit Add actions save metadata and
references in Library SQLite. Library and remote track tables share much of
their row, artwork, selection, and drag implementation, with different columns
and actions as appropriate.

## Skins and windows

`Skin` resolves logical `SpriteID` values. `WSZSkin` crops classic skin sheets;
missing sprites fall back to `DefaultSkin`, which draws the original procedural
look. `Layout` and the view geometry use logical Winamp pixels. `SkinWindow`
scales those logical bounds to physical screen points for double-size mode, so
hit testing and region paths keep the same coordinates. `DockController` snaps
and stacks the three skinned windows while respecting detached windows.

The native Library and Remote Servers windows use skin-derived colors but keep
AppKit tables, controls, scrolling, and accessibility behavior. Their contents
are not scaled by classic double-size mode.

## Saved navigation

`MusicShortcut` holds navigation state under stable source/library/playlist and
folder IDs. `MusicShortcutStore` persists the ordered list in injected
`UserDefaults`; it stores no credentials or stream URLs. The workspace owns the
sidebar and editing actions, while each browser captures/restores its own view.
Remote restoration selects the destination before connecting and preserves a
collection ID while catalog/cache requests finish. Removed collections show an
unavailable entry rather than broadening the results to every collection.
Reopening an already displayed shortcut is a no-op (remote sources must still
be connected); compare navigation state rather than the shortcut’s name/UUID,
so album cards and their artwork are not torn down on repeated clicks.

## Persistence and trust boundaries

- Window, skin, EQ, visualizer, and Library preferences use `UserDefaults`.
- Library rows live in SQLite; the remote browse cache is separate metadata.
- Jellyfin access tokens live only in Keychain. Queue entries, M3U files, logs,
  and preview hooks must never include them.
- Online artwork lookup is opt-in because it sends album and artist names to
  third parties.

For detailed invariants, see [Skin and audio notes](SKIN_AND_AUDIO_NOTES.md)
and [Library and Jellyfin notes](LIBRARY_AND_JELLYFIN_NOTES.md).
