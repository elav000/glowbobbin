# Library and Jellyfin implementation notes

These are subsystem constraints and previous bug findings. Read the relevant
section before changing the local index, artwork, remote catalog, or streaming.
The system map is in [Architecture](ARCHITECTURE.md); QA hooks are in
[Development](DEVELOPMENT.md).

## Local index and scanner

- `LibraryDatabase` uses SQLite/FTS5 in WAL mode with separate writer and
  read-only connections. Writes use a reentrant `NSRecursiveLock` because
  scanner transactions call lower-level writes. Never hold it across `await`.
- The current schema is v7. Migrations are additive and preserve existing rows.
  `tags_read` means 0 unread, 1 read, and -1 failed. New tag columns need a
  backfill because the scanner normally skips already-tagged rows. Bind broad
  numeric tags with `sqlite3_bind_int64`.
- `LibraryScanner` has one cancellable task. A replacement scan cancels and
  awaits the prior task before writing; an unavailable root never prunes rows.
  The progress callback is off-main-thread, and completion is signaled by
  `ScanProgress.finished`, not by comparing counters.
- Metadata reads may ignore Swift task cancellation on a stalled share. The
  scanner's timeout therefore uses a one-shot continuation instead of a task
  group that waits for its cancelled child. An underlying read keeps its
  `TagReadLimiter` slot until it really exits. If all slots remain occupied,
  leave unattempted tracks pending and report busy readers rather than spawning
  unlimited reads or falsely marking those tracks as failed.
- Removing a local root deletes rows by exact `root = ?`, never by path prefix.
  Targeted rescan of a folder means exact parent directory. The browser must
  preserve selection and scroll position during progress refreshes.
- `browse(limit:)` treats `limit <= 0` as unlimited. Do not reintroduce the old
  5,000-row cap: it hid most of a large library despite an accurate count.
- A full 34,280-track browse took about 0.35 seconds and artist/album grouping
  another 0.33 seconds on the development Mac. Keep both off the AppKit thread
  through `LibraryBrowseLoader`; source filtering belongs in the SQL read path.
  Cancelled reloads must not apply an outdated snapshot to the browser.
- `AppLog` lives at `Application Support/GlowBobbin/glowbobbin.log` and is available
  from Settings. Large SMB libraries justify logging interesting scan branches.

## Library conventions

- **Blank tags must become nil, never `""`.** Display falls back with
  `title ?? filename`, which an empty string defeats — a real 21k library had 17
  such rows rendering as blank lines. `AudioTagParse.blankingEmptyStrings`
  normalizes at read time.
- Cover art order is folder image -> embedded -> **opt-in** online lookup
  (`AlbumArtFetcher`: MusicBrainz -> Cover Art Archive, falling back to the
  iTunes Search API; both keyless). Online lookup is off by default because it
  sends artist/album names to a third party. `AlbumArtCache` caches **misses**
  as well as hits, or every unknown album is re-queried on each launch.
  MusicBrainz wants a descriptive User-Agent and ~1 request/sec.
- Album tags carry junk the databases lack — "All Eyez on Me Disc 1" finds
  nothing while "All Eyez on Me" resolves. `AlbumArtLookup.albumVariants` tries
  the original first, then progressively stripped names.
- Anything the scanner does runs at `.utility`. At default priority a big scan
  starves the main thread and saturates the same network volume the audio is
  streaming from — see the realtime note below.

- Technical fields come from the audio track's format description, not tags,
  so WAV and FLAC report a real bitrate.
- WAV `id3 ` tag headers use a synchsafe size in both ID3v2.3 and v2.4;
  v2.3 frame sizes remain big-endian. Skip RIFF `data` by seeking, or scanning
  large NAS WAVs will allocate the whole audio chunk. `WAVTagReaderTests` can
  check a real tagged file by setting `GLOWBOBBIN_WAV_TAG_SAMPLE` to a WAV path;
  the test expects `BT/The Emergency/01 - Track 01.wav` metadata.
- Library cells are **reused** via `makeView(withIdentifier:)`. Because rows
  recycle, `LibraryArtCell` records the track path it is showing and a late
  async thumbnail checks it before painting, or art lands on the wrong row.

## FLAC artwork

- `FLACArtworkReader` reads native PICTURE metadata directly, preferring front
  covers and skipping URI pictures. Folder artwork takes priority and is cached
  per directory to avoid opening every track just to extract identical images.
- Embedded-cover extraction is a separate opt-in setting. It preserves JPEG/PNG
  bytes and uses an exclusive write; unavailable/read-only folders must not stop
  the embedded thumbnail from displaying.

## Scan progress and targeted rescans

- ScanProgress emits before indexing and before the tag pass, with distinct
  terminal cancellation/unavailable-folder states. `pending` is this pass's tag
  count, whereas `total` remains the library count. Cancellation retains the task
  handle so successor scans await it; indexer checks cancellation before pruning.
- Context-menu rescans force rereading selected indexed paths (folder scope is
  exact parent directory); they do not prune roots or reset the whole library.
- Table reload timer only fires after new progress; retained artwork is not
  cleared when a cell still represents the same path.

## Jellyfin streaming

- `JellyfinDownloads` stores original audio plus credential-free metadata under
  Application Support, keyed by source UUID and SHA256(item ID). Publish only
  after a complete 200 response, content-length check, and AVAudioFile validation;
  temporary/partial files never count as downloaded. Use authenticated
  `Items/{id}/Download`, not a token-bearing URL. The serial coordinator owns
  cancellation; Cancel keeps completed songs, Remove Download deletes audio only.
- Playback checks downloaded references before server/account/Keychain lookup
  and opens them through the normal background file loader. Queue identity stays
  Jellyfin even offline. Corrupt/missing copies fall back to streaming. Download
  from Browse explicitly saves catalog metadata to the Library before transfer;
  download size/removal stays separate from artwork and catalog caches.

- Remote queue identity is `TrackReference.jellyfin(sourceID:itemID:)`, never a
  stream URL. Extended M3U stores it as `glowbobbin-jellyfin://<source>/<item>`;
  the token is never part of this value. `Track.url` is optional because remote
  tracks have no file URL, so metadata reads and missing-file cleanup must guard
  it.
- `Remote Servers → Add Server…` must reuse a saved source/token when the entered
  URL matches, rather than forcing a fresh Quick Connect challenge. The installed
  app's catalog probe confirmed the existing token can work even when a new
  Quick Connect attempt shows a generic failure. `finishQuickConnect` now only
  returns the token; the UI saves it once under the final source ID. Keychain
  `save` uses `SecItemUpdate` before `SecItemAdd` so a failed update does not
  delete a working credential. Never show raw URLSession errors because the
  Quick Connect `Secret` could be embedded in their request URL.
- Jellyfin 12 uses **POST** `QuickConnect/Initiate`, GET
  `QuickConnect/Connect?Secret=...`, then POST
  `Users/AuthenticateWithQuickConnect`. Supply a stable `DeviceId` in the
  `Authorization: MediaBrowser ...` header. The returned token lives only in
  Keychain (`io.github.elav000.glowbobbin.jellyfin`, account `<source-id>:<user-id>`).
  URLSession errors can include the entire failed URL, including the temporary
  Quick Connect secret; never log or display raw auth-request errors.
- The stream decoder uses `AudioFileStream` + `AVAudioConverter` to feed PCM to
  the existing player/EQ/mixer tap. For WAV/linear PCM, hand the converter an
  `AVAudioPCMBuffer`; `AVAudioCompressedBuffer` is only for compressed formats.
  Request the original with `static=true` and an authorization header. Fetch
  **bounded 256 KB HTTP ranges**, checking
  `Content-Range`, and keep a hard 8-second PCM queue limit on the URLSession
  delegate thread. An open whole-file data task let URLSession memory climb to
  gigabytes on a long track, even with a suspended task. Also set
  `AVAudioCompressedBuffer.maximumPacketSize` to at least the largest
  individual packet and `ceil(callbackBytes / packetCount)`: FLAC packet
  descriptions can leave gaps, so the callback's byte span can exceed the
  sum of packet sizes. Never use the entire received chunk as the packet size;
  that error caused multi-gigabyte allocations. Decoder errors and stalls must
  not run on the audio render thread. The focused `JellyfinStreamDecoderTests`
  drips compressed data,
  interrupts it, and checks Range recovery.

## Library gallery

- `LibraryArtworkResolver.cachedThumbnail` is a memory-only lookup for AppKit
  cell configuration. Seed album cards, artist cells, detail covers and song
  thumbnails from it before starting async loading; resetting already loaded
  artwork to a placeholder on each search update causes a visible flash.
  Remote keys include source/item/image tag/size; local lookups use the existing
  invalidatable ArtworkProvider memory cache, so explicit Fetch Album Art and
  rescans still bypass stale thumbnails. Never add disk or Keychain work to
  this synchronous path.


- Album grouping strips explicit trailing Disc/Disk/CD numbers, retaining edition
  subtitles. Descriptive subtitles after ` - ` merge only when each title has
  one explicit, distinct disc number (as on Hook: The Ultimate Edition). Disc
  sections use positive disc metadata, falling back to that suffix and then
  disc 1. Each section keeps the original track references and uses disc
  headings and track tables with Play/Add actions at album level.

- Artists and Albums are projections of the same SQLite `LibraryRow` read model
  used by Songs (`LibraryGrouping`), never direct Jellyfin browse calls. The
  album-detail play/add actions retain the original source-aware rows. Jellyfin
  artwork uses its album ID/image tag (added in schema v6) and an authenticated image
  request on demand; existing synced rows acquire these fields when re-added.
- Gallery detail documents must be flipped `NSStackView`s so their top, not
  bottom, is the initial scroll position.
- The browser bottom Add button needs an explicit 32-point height. With only
  bottom/leading constraints, AppKit stretched it to fill the window, reducing
  the Songs scroll view and gallery overlay to a one-point strip. Keep a
  minimum 400-point content height when restoring old saved window frames.
- Album track listings and Songs now use `LibraryTrackTable` for the same
  columns, cells, artwork and metadata formatting. Gallery tables show a
  compact default column set inside each album, with horizontal scrolling;
  they reuse `LibraryRow` references for multi-select, double-click playback
  and Add. Keep the album table beside the cover, because placing it below a
  large cover left only one visible row in a 400-point library window.
- Detail tables in both Artists and Albums use the compact columns Title,
  Source, Track #, Duration: their heading already supplies artist/album and
  the large cover supplies art. Songs keeps its full columns. The gallery row
  menu retains Show in Finder for local selections and disables it for remote
  Jellyfin items; `GalleryTrackTableTests` covers that distinction.
- Jellyfin 12 music-library discovery uses authenticated `GET /UserViews?UserId=…`
  (the old `/Users/{id}/Views` route may be gone). Paged audio catalog queries
  use `GET /Items` with `ParentId`, `Recursive=true`, `IncludeItemTypes=Audio`,
  `UserId`, `StartIndex`, and `Limit`. `GLOWBOBBIN_JELLYFIN_CATALOG_PROBE=1` on the
  **bundled app** fetches the saved account's first library and loads it into a
  disposable SQLite replica, printing only counts; a Keychain access prompt may
  appear after rebuilding. The live library had 11,884 audio items.
- Schema v5 introduced `remote_tracks` keyed by `(source_id,item_id)` and
  `remote_memberships` separate from selected `remote_libraries`; each complete
  library scan replaces its memberships and metadata in one rollback-capable
  transaction. Browse combines enabled or explicitly saved remote items with local rows. Library
  row actions must guard `remoteReference` before treating `path` as a local
  file (artwork, rescans, Finder reveal, and file-URL dragging).
- The Library browser source popup filters the same rows across Songs, Artists,
  and Albums. Preview a source with `GLOWBOBBIN_OPEN_SEARCH=1
  GLOWBOBBIN_LIBRARY_SOURCE=local` (or a saved Jellyfin host/UUID), combined with
  `GLOWBOBBIN_LIBRARY_VIEW` and `GLOWBOBBIN_LIBRARY_RENDER`. Source actions must
  restore the selected source before opening the remote browser. Column
  autosave can mask changes to default visible columns during visual QA.
- AppKit stretched gallery `NSImageView` frames vertically despite equal
  width/height constraints (a 36pt artist image became 36.5×45pt). Keep the
  visible image square via `SquareArtworkView`'s manually laid out child view;
  this applies to artist rows, album headers, and album cards. Gallery scroll
  surfaces use an outer shadow layer and an inner rounded, clipped scroll view.
  Preview selected album tracks with `GLOWBOBBIN_LIBRARY_TRACK_PREVIEW=0` and use
  `GLOWBOBBIN_LIBRARY_DETAIL_SCROLL=160` if a short render clips the track row.
- Footer controls need matching explicit heights: anchoring two AppKit buttons
  to the same bottom edge does not align their tops when one uses intrinsic height.

## Remote server browsing

- `MusicWorkspaceWindowController` reparents each controller's content view once,
  keeping its data/controller alive. Library/Browse shortcuts select the shared
  window. The sidebar owns collection/server selection and category navigation;
  Sidebar cells reserve a fixed icon column and title origin because SF Symbols
  have different intrinsic widths.
  The sidebar reparents the existing collection/saved-music popup controls;
  each controller keeps its original menu, target, selection and data logic.
  The source separator and Library results share a fixed 135-point top inset;
  navigation anchors to the separator so hiding collection controls cannot
  shift the Songs/Artists/Albums rows.
  Workspace owns their visibility, hiding the remote collection filter for
  Playlists/Folders. Do not let the embedded remote controller unhide its filter
  while the workspace is presenting My Library.
  Embedded controllers hide their segmented controls, and the remote server
  picker is mirrored by the sidebar without resetting an existing session.
  Remote Folders preserves the former Libraries hierarchy. Settings → Remote Servers hosts Connect/Disconnect and Play by ID buttons, account and cache controls. Disconnected sidebar source items remain selectable and labeled Disconnected; an adjacent status button connects or disconnects the selected source. Sheet presentation must
  use `presentationWindow` after embedding, since the original window no longer
  owns the content. Preview hooks capture the workspace root, including sidebar.
- Album overflow actions retain the album's complete original rows, independent
  of selected tracks. Saved state checks all stable remote references against
  enabled memberships or explicit saves; partial albums still allow Add.

- Library and Browse keep their search fields at the upper right, aligned with
  the heading and using the same 240-point width. Browse selection actions
  remain below its category controls and collapse out of album detail.
- In album detail, hide top-row selection actions and keep album actions by
  the heading; individual song actions live in the track context menu. Songs
  labels the import action Add Selected Songs to Library. The local Library
  offers Remove from Library for remote songs and album tracks, deleting only
  GlowBobbin saved references/memberships/metadata, never server items. Explicitly
  adding again or syncing the containing library can restore removed items.

- `Windows → Remote Servers…` and `Library Options → View Remote Servers…`
  open the same Jellyfin browser. It opens disconnected without reading
  Keychain; Connect in Settings → Remote Servers or the sidebar connection button loads its token and
  starts browsing only after the window is visible. Disconnect clears the
  browser session without deleting the saved account. Keep the token in memory
  for this browser session so changing tabs does not prompt again. Selecting a
  different server disconnects until Connect is clicked for that server.
  Do not trigger a whole-library sync or a library-selection dialog on connection.
- The remote browser starts at `UserViews` music libraries, then navigates via
  `Items?ParentId=<current>&Recursive=false`. Search uses `SearchTerm` and
  `Recursive=true` with that same `ParentId`; at the root it searches each
  accessible music library. A selected container imports its recursive audio catalog;
  selected audio items import directly. Both save only metadata and stable
  Jellyfin item references, so playback streams later.
- Schema v7 `remote_saved_items` keeps explicitly added search/browse results
  visible independently of older `remote_memberships` library syncs. Remote
  browse/count queries dedupe by `(source_id,item_id)`; pruning a synced
  library must preserve saved items. Signing out deletes saved rows too.
- A saved Jellyfin 12 account returned Folder, MusicArtist, and MusicAlbum
  children under its music view. Run live probes from the signed app bundle;
  the bare SwiftPM executable may use a different defaults domain.
- Library Songs and gallery tables publish remote rows as a private
  `com.glowbobbin.library-track` pasteboard item (stable item reference plus
  display title/duration). `SkinDragView` accepts it for the playlist through
  `onLibraryTracksDropped`; local rows retain normal file-URL drags.
- Source labels use the official Jellyfin mark and `JellyfinSource.displayName`:
  a trimmed optional nickname, falling back to host:port for unnamed accounts.
  Settings → Remote Servers saves names by stable source ID without refreshing
  or disconnecting the browser. The optional Codable field preserves existing
  saved accounts, and renaming never changes tokens or track references. The official
  4× PNG lives in `Resources`, is copied by `bundle.sh`, and has attribution
  in `THIRD_PARTY_NOTICES.md`. Keep the Source column
  wide enough for the mark and host:port.
- The Remote Servers importer uses a collection grid for music libraries,
  artists, albums, and folders, plus `LibraryTrackTable` for audio results.
  Both may appear at once within a folder or scoped search. `searchMusic`
  requests Audio/MusicAlbum/MusicArtist/Folder beneath the current ParentId;
  root search repeats that request per accessible music library and dedupes IDs.
  Keep navigation separate from the Add action, which saves remote references
  for streaming through the normal Library and playlist.
- Remote Servers has Songs/Artists/Albums/Playlists/Folders modes (`.folders` remains
  the internal case and `GLOWBOBBIN_REMOTE_VIEW=folders` remains a preview alias).
  Its `NSMenuItemValidation` also runs for the server and music-library pop-ups;
  validate those menu items independently of track selection.
  Music modes fetch
  each selected server music library's audio catalog into a transient
  `LibraryRow` projection and reuse `LibraryGalleryView`/`LibraryTrackTable`.
  `JellyfinCatalogCache` saves metadata separately under Application Support,
  keyed to source/server/user, so a later launch can show the last catalog
  while a refresh runs. Opening Remote Servers or selecting a server checks
  `MinDateLastSaved` (snapshot timestamp minus 10 minutes) for quick item
  updates, then does a full background refresh to catch removals and missed
  changes. The stored timestamp is taken before the full catalog paging begins;
  do not advance it after paging or edits during the fetch may be skipped by
  the next incremental check. Cached items are never imported into Library
  SQLite. Jellyfin item DTOs have ETags, but the paged `Items` query has no
  established whole-result conditional ETag; do not assume a count-only probe
  proves the metadata is unchanged. Search filters title/artist/album in Songs,
  artist name in Artists, and album/artist in Albums. Refresh each music library
  independently: a failed Jellyfin view retains its cached rows and warning
  state while successful libraries reconcile normally. The library picker marks
  failed views and selecting one explains whether saved results are being shown.
  A library-level 404 is permanent: discard that library's cached rows and
  picker entry. Jellyfin 12 may leave a deleted view in `UserViews` while its
  child query returns 400; confirm the view through `Users/{user}/Items/{id}`
  and normalize its 404 before eviction. Other failures retain cached rows.
  Album cards prefer Jellyfin album artwork, then any grouped track with a
  primary image. This supports servers whose music-library roots prevent
  Jellyfin from creating a shared album item.
  Libraries retains the
  live recursive scoped server search and card/table browser. `GalleryTrackTable`
  uses a narrower remote detail column set and an "Add to GlowBobbin Library"
  menu label in this mode. Play actions queue remote refs in the GlowBobbin
  playlist without saving to SQLite; Add actions explicitly save them.
  Remote Songs/Libraries tables and remote gallery detail tables expose only
  metadata Jellyfin supplies (no local BPM/key or redundant Source), with a
  shared header column chooser and separate `NSTableView` autosave names
  (`GlowBobbinRemoteTrackColumns`, `GlowBobbinRemoteDetailColumns`). Header sorting
  uses `RemoteTrackSort`; missing metadata stays last in both directions.
  Album/artist context actions on loose tracks use the loaded catalog, with
  Jellyfin album IDs preferred over matching album names, and are unavailable
  until the catalog arrives. Keep remote playback actions out of Library SQLite.
  Remote song and album-detail track tables use the same
  `LibraryDraggedTrack` pasteboard type as Library Songs. The playlist drop
  target accepts remote references directly; Play Now, Play Next, Add to
  Playlist, and drag must never call `saveRemoteItems`. `GalleryTrackTable`
  sits inside the artist/album detail scroller: its inner horizontal scroller
  forwards vertical wheel events to the outer detail scroller, or a pointer
  over the tracks cannot scroll through a long artist. Keyboard selection also
  needs to convert the selected NSTableView row rect into the outer document's
  coordinates and call `scrollToVisible` there; NSTableView only auto-scrolls
  its inner clip view, leaving rows selected offscreen. Set
  `scroll.autohidesScrollers = true` or a short album gets a blank grey
  horizontal scrollbar below its last row. Its fixed height must
  include the NSTableView header and the horizontal scroller as well as every
  row; a 28-point allowance clipped the final row for short albums in both
  local Library and Remote Servers.
  The remote Songs/Artists/Albums music-library filter uses an GlowBobbin-only
  `GlowBobbinLibraryId` on cached catalog items, assigned from the ParentId used
  for each per-library recursive request. Cache snapshots also hold the music
  library names for an immediate picker on later visits. Old snapshots lack
  these fields and become fully filterable after the next background refresh.
  Connection input accepts a bare MagicDNS hostname or IP with port, adding
  `http://` by default. Before another Quick Connect challenge, probe the
  public Jellyfin server ID; an alternate address for the same saved server
  reuses its source ID and Keychain token rather than creating a duplicate.
  The bundle's former `NSAllowsLocalNetworking` exception did NOT cover
  Tailscale MagicDNS `*.ts.net`: a signed-bundle request failed with ATS URL
  error -1022 even though `curl` and an unbundled URLSession got HTTP 200.
  Configurable HTTP server hosts need `NSAllowsArbitraryLoads` in Info.plist;
  `GLOWBOBBIN_JELLYFIN_DNS_PROBE=<hostname:port>` checks `System/Info/Public`
  from inside the app bundle and prints only reachability.
  Server playlist edits use `Items?IncludeItemTypes=Playlist&Recursive=true`
  for the connected user and `POST Playlists/{id}/Items` with comma-separated
  `Ids` and `UserId`. Keep the token in the authorization header. Expand
  collection cards through the existing audio catalog path before appending;
  gallery and track actions already carry stable remote item IDs. This action
  must not write to Library SQLite or the GlowBobbin playback queue.
  The Playlists tab reads `GET Playlists/{id}/Items` without sorting. Its
  `PlaylistItemId` identifies an occurrence, even when two entries reference
  the same audio item. Reorder with `POST Playlists/{id}/Items/{entryId}/Move/{index}`
  and remove with `DELETE Playlists/{id}/Items?EntryIds=...`; then reload the
  server order. Keep playlist browsing separate from the cached music catalog.
  `JellyfinPlaylistCache` stores the last list and ordered entries under the
  source/server/user identity, never credentials. Show its list before the live
  response and let disconnected users browse it without loading Keychain.
  A cached order must remain read-only until its current server listing loads,
  since a stale row index could move the wrong entry. Sign-out removes the
  playlist snapshot with the catalog cache.
  The server picker is a saved account choice; label the separate button
  `Add Server…` when an account already exists. Keep explicit Connect/Disconnect and Play by ID buttons in Settings → Remote Servers and
  Sign Out in Settings → Remote Servers; the button shows connection state without
  a separate indicator. Show connection errors just below that row. Place
  Add to Playlist and Add to Library above the results,
  with result activity text below the results. Add to Playlist and Return
  with selected tracks queue without starting playback; double-click plays now.
  Windows
  ▸ Remote Servers… uses ⌘⇧R and toggles the window; direct open callbacks
  always show it, so connecting cannot accidentally hide the browser.
  Initializing the remote browser already calls `refreshSources`; do not call
  it again immediately from AppDelegate. `catalogIsLoading` must remain true until cache or server rows
  arrive; an accidental reset made all three tabs look permanently empty.
  The real QA server has 11,884 tracks / 3,535 artists; a 12-second render
  can still catch the initial loading state, so allow ~40 seconds without a
  warm cache when inspecting live category views.
- `JellyfinCatalogRefreshPolicy` gives a same-server browser a five-minute
  quiet period. Reopening a stale Songs/Artists/Albums view starts a full
  background reconciliation while preserving its visible rows. Keep the
  generation guard so an older request cannot overwrite a later source.
- Render the remote content view with a window background color or offscreen
  captures have a black transparent backdrop. Preview variables are listed in
  [Development](DEVELOPMENT.md).
- The scoped mixed-type search returned Artist, Folder, and Audio results
  from Jellyfin 12. Use the bundled search probe when changing IncludeItemTypes
  or ParentId behavior; see [Development](DEVELOPMENT.md).
