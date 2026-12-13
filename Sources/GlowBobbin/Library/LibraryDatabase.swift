// Sources/GlowBobbin/Library/LibraryDatabase.swift
import Foundation
import SQLite3

enum SortColumn: String, CaseIterable {
    case title, artist, albumArtist, album, trackNo, discNo, year, genre, duration
    case bitrate, sampleRate, bpm, key
    var column: String {
        switch self {
        case .title: return "title"
        case .artist: return "artist"
        case .albumArtist: return "album_artist"
        case .album: return "album"
        case .trackNo: return "track_no"
        case .discNo: return "disc_no"
        case .year: return "year"
        case .genre: return "genre"
        case .duration: return "duration"
        case .bitrate: return "bitrate"
        case .sampleRate: return "sample_rate"
        case .bpm: return "bpm"
        case .key: return "initial_key"
        }
    }
}

enum LibraryBrowseSource: Equatable {
    case all
    case local
    case jellyfin(UUID)
}

/// One indexed audio file.
struct LibraryRow {
    var path: String
    var root: String
    var filename: String
    var artist: String?
    var albumArtist: String?
    var album: String?
    var title: String?
    var trackNo: Int?
    var discNo: Int?
    var year: Int?
    var genre: String?
    var duration: Double?
    var size: Int64
    var mtime: Int64
    var tagsRead: Int          // 0 unread, 1 read, -1 tried-and-failed
    // Schema v3: technical/DJ fields.
    var bitrate: Int?          // kbps, computed for lossless too
    var sampleRate: Int?       // Hz
    var channels: Int?
    var bitDepth: Int?         // lossless only
    var codec: String?         // MP3, FLAC, AAC, ...
    var bpm: Double?
    var key: String?           // ID3 TKEY / Serato's initial key
    /// Nil for indexed files. Jellyfin identity does not depend on a URL.
    var remoteReference: TrackReference? = nil
    var albumItemID: String? = nil
    var albumImageTag: String? = nil
    var primaryImageTag: String? = nil
}

struct RemoteLibrary: Equatable {
    let sourceID: UUID
    let id: String
    let name: String
    let enabled: Bool
    let available: Bool
    let lastSynced: Date?
    let trackCount: Int
}

/// Thin wrapper over the system SQLite (`import SQLite3`) holding the Library
/// index. Opened WAL; treat one instance as the single serialized writer. A
/// `tracks` table carries structured columns; an external-content FTS5 table
/// `track_fts` (kept in sync by triggers) powers text search over
/// path/filename/artist/title/album.
///
/// The DB file must live on LOCAL disk — never on a network share (SQLite over
/// SMB/NFS corrupts). Callers are responsible for choosing a local path.
final class LibraryDatabase {
    private var writeDB: OpaquePointer?
    private var readDB: OpaquePointer?
    // Serializes ALL writes across threads. NSRecursiveLock (NOT a serial
    // queue) because `transaction { }` holds the lock while its closure calls
    // `upsert`/`applyTags`/`markFailed`, which re-acquire it on the SAME thread
    // — a non-reentrant lock would deadlock there. FULLMUTEX only serializes
    // individual C calls, not a multi-statement BEGIN…COMMIT, so this lock is
    // what keeps a concurrent writer from interleaving into an open transaction.
    private let writeLock = NSRecursiveLock()
    // SQLite wants a copy of bound text; -1 == SQLITE_TRANSIENT.
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init?(path: String) {
        let wflags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &writeDB, wflags, nil) == SQLITE_OK else {
            if writeDB != nil { sqlite3_close(writeDB) }
            return nil
        }
        exec("PRAGMA journal_mode=WAL;", on: writeDB)
        exec("PRAGMA synchronous=NORMAL;", on: writeDB)
        exec("PRAGMA busy_timeout=5000;", on: writeDB)
        createSchema()
        let rflags = SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX
        if sqlite3_open_v2(path, &readDB, rflags, nil) == SQLITE_OK {
            exec("PRAGMA busy_timeout=5000;", on: readDB)
        }
    }

    deinit {
        if readDB != nil { sqlite3_close(readDB) }
        if writeDB != nil { sqlite3_close(writeDB) }
    }

    private var reader: OpaquePointer? { readDB ?? writeDB }

    // MARK: Schema

    @discardableResult
    private func exec(_ sql: String, on conn: OpaquePointer?) -> Bool {
        if sqlite3_exec(conn, sql, nil, nil, nil) == SQLITE_OK { return true }
        NSLog("LibraryDatabase: exec failed: \(String(cString: sqlite3_errmsg(conn)))")
        return false
    }

    private func createSchema() {
        // Create the v1-shape base table so a fresh DB then migrates uniformly.
        // `tracks` intentionally uses an implicit integer rowid (NOT WITHOUT ROWID):
        // the FTS external-content mapping (content_rowid='rowid') and the
        // ai/ad/au triggers depend on that stable integer rowid. Do not add
        // WITHOUT ROWID to the tracks table.
        exec("""
        CREATE TABLE IF NOT EXISTS tracks (
          path TEXT PRIMARY KEY,
          root TEXT NOT NULL,
          filename TEXT NOT NULL,
          artist TEXT, title TEXT, album TEXT,
          duration REAL, size INTEGER NOT NULL, mtime INTEGER NOT NULL,
          tags_read INTEGER NOT NULL DEFAULT 0,
          indexed_at INTEGER NOT NULL
        );
        """, on: writeDB)
        if userVersion() < 2 { migrateToV2() }
        if userVersion() < 3 { migrateToV3() }
        if userVersion() < 4 {
            // Native Vorbis comments were previously missed. Preserve displayed
            // values until the background scanner replaces them with real tags.
            exec("UPDATE tracks SET tags_read=0 WHERE lower(path) LIKE '%.flac';", on: writeDB)
            exec("PRAGMA user_version=4;", on: writeDB)
        }
        if userVersion() < 5 {
            exec("""
            CREATE TABLE IF NOT EXISTS remote_libraries (
              source_id TEXT NOT NULL, library_id TEXT NOT NULL, name TEXT NOT NULL,
              enabled INTEGER NOT NULL DEFAULT 0, available INTEGER NOT NULL DEFAULT 1,
              last_synced INTEGER,
              PRIMARY KEY (source_id, library_id)
            );
            CREATE TABLE IF NOT EXISTS remote_tracks (
              source_id TEXT NOT NULL, item_id TEXT NOT NULL, title TEXT,
              artist TEXT, album_artist TEXT, album TEXT, track_no INTEGER,
              disc_no INTEGER, year INTEGER, genre TEXT, duration REAL,
              size INTEGER, bitrate INTEGER, sample_rate INTEGER, channels INTEGER,
              bit_depth INTEGER, codec TEXT,
              PRIMARY KEY (source_id, item_id)
            );
            CREATE TABLE IF NOT EXISTS remote_memberships (
              source_id TEXT NOT NULL, item_id TEXT NOT NULL, library_id TEXT NOT NULL,
              PRIMARY KEY (source_id, item_id, library_id)
            );
            CREATE INDEX IF NOT EXISTS idx_remote_memberships_library
              ON remote_memberships(source_id, library_id);
            PRAGMA user_version=5;
            """, on: writeDB)
        }
        if userVersion() < 6 {
            for column in ["album_item_id TEXT", "album_image_tag TEXT", "primary_image_tag TEXT"] {
                exec("ALTER TABLE remote_tracks ADD COLUMN \(column);", on: writeDB)
            }
            exec("PRAGMA user_version=6;", on: writeDB)
        }
        if userVersion() < 7 {
            exec("""
            CREATE TABLE IF NOT EXISTS remote_saved_items (
              source_id TEXT NOT NULL, item_id TEXT NOT NULL,
              saved_at INTEGER NOT NULL,
              PRIMARY KEY (source_id, item_id)
            );
            PRAGMA user_version=7;
            """, on: writeDB)
        }
    }

    private func userVersion() -> Int {
        let stmt = prepare("PRAGMA user_version;", on: writeDB); defer { sqlite3_finalize(stmt) }
        return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int64(stmt, 0)) : 0
    }

    private func migrateToV2() {
        // Additive: add each new column if missing (ignore "duplicate column" errors).
        for col in ["album_artist TEXT", "track_no INTEGER", "disc_no INTEGER",
                    "year INTEGER", "genre TEXT"] {
            exec("ALTER TABLE tracks ADD COLUMN \(col);", on: writeDB)
        }
        // Rebuild FTS to the wider column set.
        exec("DROP TRIGGER IF EXISTS tracks_ai;", on: writeDB)
        exec("DROP TRIGGER IF EXISTS tracks_ad;", on: writeDB)
        exec("DROP TRIGGER IF EXISTS tracks_au;", on: writeDB)
        exec("DROP TABLE IF EXISTS track_fts;", on: writeDB)
        createFTSAndTriggers()
        exec("INSERT INTO track_fts(track_fts) VALUES('rebuild');", on: writeDB)
        // Sort indexes.
        for idx in ["artist", "album_artist", "album", "title", "track_no", "year", "genre"] {
            exec("CREATE INDEX IF NOT EXISTS idx_tracks_\(idx) ON tracks(\(idx));", on: writeDB)
        }
        exec("PRAGMA user_version=2;", on: writeDB)
    }

    /// v3 adds technical/DJ columns. Additive like v2, but the new fields also
    /// need **backfilling**: the scanner only visits rows with `tags_read=0`,
    /// and "Rescan" merely retries failures (`-1`), so already-tagged rows would
    /// keep blank BPM/bitrate cells forever. Marking everything unread makes the
    /// existing background scan fill them in, with its usual progress reporting.
    private func migrateToV3() {
        for col in ["bitrate INTEGER", "sample_rate INTEGER", "channels INTEGER",
                    "bit_depth INTEGER", "codec TEXT", "bpm REAL", "initial_key TEXT"] {
            exec("ALTER TABLE tracks ADD COLUMN \(col);", on: writeDB)
        }
        for idx in ["bitrate", "bpm", "initial_key", "sample_rate"] {
            exec("CREATE INDEX IF NOT EXISTS idx_tracks_\(idx) ON tracks(\(idx));", on: writeDB)
        }
        exec("UPDATE tracks SET tags_read=0;", on: writeDB)
        exec("PRAGMA user_version=3;", on: writeDB)
    }

    /// Creates the wide FTS5 external-content table and its ai/ad/au triggers.
    /// Column set: path, filename, artist, album_artist, album, title, genre.
    private func createFTSAndTriggers() {
        exec("""
        CREATE VIRTUAL TABLE IF NOT EXISTS track_fts USING fts5(
          path, filename, artist, album_artist, album, title, genre,
          content='tracks', content_rowid='rowid'
        );
        """, on: writeDB)
        exec("""
        CREATE TRIGGER IF NOT EXISTS tracks_ai AFTER INSERT ON tracks BEGIN
          INSERT INTO track_fts(rowid, path, filename, artist, album_artist, album, title, genre)
          VALUES (new.rowid, new.path, new.filename, new.artist, new.album_artist, new.album, new.title, new.genre);
        END;
        """, on: writeDB)
        exec("""
        CREATE TRIGGER IF NOT EXISTS tracks_ad AFTER DELETE ON tracks BEGIN
          INSERT INTO track_fts(track_fts, rowid, path, filename, artist, album_artist, album, title, genre)
          VALUES ('delete', old.rowid, old.path, old.filename, old.artist, old.album_artist, old.album, old.title, old.genre);
        END;
        """, on: writeDB)
        exec("""
        CREATE TRIGGER IF NOT EXISTS tracks_au AFTER UPDATE ON tracks BEGIN
          INSERT INTO track_fts(track_fts, rowid, path, filename, artist, album_artist, album, title, genre)
          VALUES ('delete', old.rowid, old.path, old.filename, old.artist, old.album_artist, old.album, old.title, old.genre);
          INSERT INTO track_fts(rowid, path, filename, artist, album_artist, album, title, genre)
          VALUES (new.rowid, new.path, new.filename, new.artist, new.album_artist, new.album, new.title, new.genre);
        END;
        """, on: writeDB)
    }

    // MARK: Bind/read helpers

    private func prepare(_ sql: String, on conn: OpaquePointer?) -> OpaquePointer? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(conn, sql, -1, &stmt, nil) == SQLITE_OK else {
            sqlite3_finalize(stmt)   // finalize any partially-allocated statement
            return nil
        }
        return stmt
    }

    private func bindText(_ stmt: OpaquePointer?, _ idx: Int32, _ value: String?) {
        if let value { sqlite3_bind_text(stmt, idx, value, -1, LibraryDatabase.transient) }
        else { sqlite3_bind_null(stmt, idx) }
    }

    private func bindInt(_ stmt: OpaquePointer?, _ idx: Int32, _ value: Int?) {
        if let value { sqlite3_bind_int64(stmt, idx, Int64(value)) }
        else { sqlite3_bind_null(stmt, idx) }
    }

    private func bindDouble(_ stmt: OpaquePointer?, _ idx: Int32, _ value: Double?) {
        if let value { sqlite3_bind_double(stmt, idx, value) }
        else { sqlite3_bind_null(stmt, idx) }
    }

    private func columnText(_ stmt: OpaquePointer?, _ idx: Int32) -> String? {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL,
              let c = sqlite3_column_text(stmt, idx) else { return nil }
        return String(cString: c)
    }

    private func columnDouble(_ stmt: OpaquePointer?, _ idx: Int32) -> Double? {
        sqlite3_column_type(stmt, idx) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, idx)
    }

    private func columnInt(_ stmt: OpaquePointer?, _ idx: Int32) -> Int? {
        sqlite3_column_type(stmt, idx) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(stmt, idx))
    }

    /// Run a write statement to completion, logging any real failure.
    private func stepWrite(_ stmt: OpaquePointer?) {
        let rc = sqlite3_step(stmt)
        if rc != SQLITE_DONE && rc != SQLITE_ROW {
            NSLog("LibraryDatabase: step failed (\(rc)): \(String(cString: sqlite3_errmsg(writeDB)))")
        }
    }

    // MARK: Transaction

    /// Batch many writes into one transaction (bounds write-lock hold time).
    func transaction(_ body: () -> Void) {
        writeLock.lock(); defer { writeLock.unlock() }
        exec("BEGIN IMMEDIATE;", on: writeDB)
        body()
        exec("COMMIT;", on: writeDB)
    }

    // MARK: Writes

    func upsert(_ row: LibraryRow) {
        writeLock.lock(); defer { writeLock.unlock() }
        let sql = """
        INSERT INTO tracks (path, root, filename, artist, album_artist, album, title,
          track_no, disc_no, year, genre, duration, size, mtime, tags_read, indexed_at)
        VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
        ON CONFLICT(path) DO UPDATE SET
          root=excluded.root, filename=excluded.filename,
          artist=excluded.artist, album_artist=excluded.album_artist, album=excluded.album,
          title=excluded.title, track_no=excluded.track_no, disc_no=excluded.disc_no,
          year=excluded.year, genre=excluded.genre,
          duration=excluded.duration, size=excluded.size, mtime=excluded.mtime,
          tags_read=excluded.tags_read, indexed_at=excluded.indexed_at;
        """
        let stmt = prepare(sql, on: writeDB); defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, row.path)
        bindText(stmt, 2, row.root)
        bindText(stmt, 3, row.filename)
        bindText(stmt, 4, row.artist)
        bindText(stmt, 5, row.albumArtist)
        bindText(stmt, 6, row.album)
        bindText(stmt, 7, row.title)
        bindInt(stmt, 8, row.trackNo)
        bindInt(stmt, 9, row.discNo)
        bindInt(stmt, 10, row.year)
        bindText(stmt, 11, row.genre)
        bindDouble(stmt, 12, row.duration)
        sqlite3_bind_int64(stmt, 13, row.size)
        sqlite3_bind_int64(stmt, 14, row.mtime)
        sqlite3_bind_int(stmt, 15, Int32(row.tagsRead))
        sqlite3_bind_int64(stmt, 16, Int64(Date().timeIntervalSince1970))
        stepWrite(stmt)
    }

    func applyTags(path: String, tags: AudioTags) {
        writeLock.lock(); defer { writeLock.unlock() }
        let sql = """
        UPDATE tracks SET artist=?, album_artist=?, album=?, title=?, track_no=?, disc_no=?,
          year=?, genre=?, duration=?, bitrate=?, sample_rate=?, channels=?, bit_depth=?,
          codec=?, bpm=?, initial_key=?, tags_read=1 WHERE path=?;
        """
        let stmt = prepare(sql, on: writeDB); defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, tags.artist); bindText(stmt, 2, tags.albumArtist)
        bindText(stmt, 3, tags.album);  bindText(stmt, 4, tags.title)
        bindInt(stmt, 5, tags.trackNo); bindInt(stmt, 6, tags.discNo)
        bindInt(stmt, 7, tags.year);    bindText(stmt, 8, tags.genre)
        bindDouble(stmt, 9, tags.duration)
        bindInt(stmt, 10, tags.bitrate);    bindInt(stmt, 11, tags.sampleRate)
        bindInt(stmt, 12, tags.channels);   bindInt(stmt, 13, tags.bitDepth)
        bindText(stmt, 14, tags.codec);     bindDouble(stmt, 15, tags.bpm)
        bindText(stmt, 16, tags.key);       bindText(stmt, 17, path)
        stepWrite(stmt)
    }

    /// Thin shim for callers using the old signature; delegates to new `applyTags(path:tags:)`.
    /// Retired in Task 7 when LibraryProvider is updated.
    func applyTags(path: String, artist: String?, title: String?, album: String?, duration: Double?) {
        writeLock.lock(); defer { writeLock.unlock() }
        applyTags(path: path, tags: AudioTags(artist: artist, title: title, album: album,
            albumArtist: nil, trackNo: nil, discNo: nil, year: nil, genre: nil, duration: duration))
    }

    func markFailed(path: String) {
        writeLock.lock(); defer { writeLock.unlock() }
        let stmt = prepare("UPDATE tracks SET tags_read=-1 WHERE path=?;", on: writeDB)
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, path); stepWrite(stmt)
    }

    func resetFailed() {
        writeLock.lock(); defer { writeLock.unlock() }
        exec("UPDATE tracks SET tags_read=0 WHERE tags_read=-1;", on: writeDB)
    }

    /// Every track on an album, in disc/track order — what "Play Album" needs.
    /// Matched on artist *and* album so identically-named albums by different
    /// artists (Greatest Hits, and so on) don't merge into one.
    func rows(album: String, artist: String?) -> [LibraryRow] {
        let cols = browseColumns
        let sql: String
        if artist == nil {
            sql = "SELECT \(cols) FROM tracks t WHERE t.album = ? ORDER BY t.disc_no, t.track_no, t.title;"
        } else {
            sql = """
            SELECT \(cols) FROM tracks t
            WHERE t.album = ? AND (t.album_artist = ? OR t.artist = ?)
            ORDER BY t.disc_no, t.track_no, t.title;
            """
        }
        let stmt = prepare(sql, on: reader); defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, album)
        if let artist { bindText(stmt, 2, artist); bindText(stmt, 3, artist) }
        return hydrateRows(stmt)
    }

    /// Every track by an artist, grouped by album then disc/track order.
    func rows(artist: String) -> [LibraryRow] {
        let sql = """
        SELECT \(browseColumns) FROM tracks t
        WHERE t.artist = ? OR t.album_artist = ?
        ORDER BY t.album, t.disc_no, t.track_no, t.title;
        """
        let stmt = prepare(sql, on: reader); defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, artist); bindText(stmt, 2, artist)
        return hydrateRows(stmt)
    }

    /// Tracks directly inside a folder. This deliberately avoids browsing the
    /// entire library when a context-menu "Rescan Folder" is requested.
    func rows(inDirectory directory: String) -> [LibraryRow] {
        let sql = """
        SELECT \(browseColumns) FROM tracks t
        WHERE substr(t.path, 1, length(?) + 1) = ? || '/'
          AND instr(substr(t.path, length(?) + 2), '/') = 0
        ORDER BY t.filename;
        """
        let stmt = prepare(sql, on: reader); defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, directory); bindText(stmt, 2, directory); bindText(stmt, 3, directory)
        return hydrateRows(stmt)
    }

    func untaggedPaths(limit: Int) -> [String] {
        let stmt = prepare("SELECT path FROM tracks WHERE tags_read=0 LIMIT ?;", on: reader)
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, Int32(min(max(0, limit), Int(Int32.max))))
        var out: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW { out.append(columnText(stmt, 0) ?? "") }
        return out
    }

    func delete(path: String) {
        writeLock.lock(); defer { writeLock.unlock() }
        let sql = "DELETE FROM tracks WHERE path=?;"
        let stmt = prepare(sql, on: writeDB); defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, path)
        stepWrite(stmt)
    }

    // MARK: Reads

    // MARK: Browse

    /// Column list shared by every query that hydrates a `LibraryRow`.
    private var browseColumns: String {
        "t.path,t.root,t.filename,t.artist,t.album_artist,t.album,t.title,t.track_no,t.disc_no,t.year,t.genre,t.duration,t.size,t.mtime,t.tags_read,t.bitrate,t.sample_rate,t.channels,t.bit_depth,t.codec,t.bpm,t.initial_key"
    }

    private func hydrateRows(_ stmt: OpaquePointer?) -> [LibraryRow] {
        var rows: [LibraryRow] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            var row = LibraryRow(
                path: columnText(stmt, 0) ?? "",
                root: columnText(stmt, 1) ?? "",
                filename: columnText(stmt, 2) ?? "",
                artist: columnText(stmt, 3),
                albumArtist: columnText(stmt, 4),
                album: columnText(stmt, 5),
                title: columnText(stmt, 6),
                trackNo: columnInt(stmt, 7),
                discNo: columnInt(stmt, 8),
                year: columnInt(stmt, 9),
                genre: columnText(stmt, 10),
                duration: columnDouble(stmt, 11),
                size: sqlite3_column_int64(stmt, 12),
                mtime: sqlite3_column_int64(stmt, 13),
                tagsRead: Int(sqlite3_column_int(stmt, 14)),
                bitrate: columnInt(stmt, 15),
                sampleRate: columnInt(stmt, 16),
                channels: columnInt(stmt, 17),
                bitDepth: columnInt(stmt, 18),
                codec: columnText(stmt, 19),
                bpm: columnDouble(stmt, 20),
                key: columnText(stmt, 21))
            if sqlite3_column_count(stmt) >= 24,
               let source = columnText(stmt, 22).flatMap(UUID.init(uuidString:)),
               let item = columnText(stmt, 23) {
                row.remoteReference = .jellyfin(sourceID: source, itemID: item)
            }
            if sqlite3_column_count(stmt) >= 27 {
                row.albumItemID = columnText(stmt, 24)
                row.albumImageTag = columnText(stmt, 25)
                row.primaryImageTag = columnText(stmt, 26)
            }
            rows.append(row)
        }
        return rows
    }

    private func browseLocal(sort: SortColumn, ascending: Bool, filter: String?, limit: Int) -> [LibraryRow] {
        let cols = browseColumns
        let dir = ascending ? "ASC" : "DESC"
        let match = (filter?.isEmpty == false) ? LibraryQuery.ftsMatch(for: filter!) : ""
        let sql: String
        if match.isEmpty {
            sql = "SELECT \(cols) FROM tracks t ORDER BY (t.\(sort.column) IS NULL), t.\(sort.column) \(dir) LIMIT ?;"
        } else {
            sql = """
            SELECT \(cols) FROM track_fts JOIN tracks t ON t.rowid=track_fts.rowid
            WHERE track_fts MATCH ? ORDER BY (t.\(sort.column) IS NULL), t.\(sort.column) \(dir) LIMIT ?;
            """
        }
        let stmt = prepare(sql, on: reader); defer { sqlite3_finalize(stmt) }
        var idx: Int32 = 1
        if !match.isEmpty { bindText(stmt, idx, match); idx += 1 }
        // SQLite treats a negative LIMIT as unlimited; `limit <= 0` means
        // "everything", so the browser can show a whole library rather than
        // silently truncating it.
        let bound = limit <= 0 ? Int32(-1) : Int32(min(limit, Int(Int32.max)))
        sqlite3_bind_int(stmt, idx, bound)
        return hydrateRows(stmt)
    }

    /// The browser combines local files with tracks in enabled Jellyfin
    /// libraries. Membership is separate from track identity, so an item in
    /// two libraries appears once and keeps the same queue reference.
    func browse(sort: SortColumn, ascending: Bool, filter: String?, limit: Int,
                source: LibraryBrowseSource = .all) -> [LibraryRow] {
        var rows: [LibraryRow] = []
        if source != .local {
            let sourceID: UUID?
            if case .jellyfin(let id) = source { sourceID = id } else { sourceID = nil }
            rows = browseRemote(filter: filter, sourceID: sourceID)
        }
        if source == .all || source == .local {
            rows.append(contentsOf: browseLocal(sort: sort, ascending: ascending, filter: filter, limit: 0))
        }
        rows.sort { a, b in
            let aMissing = sortValueMissing(a, column: sort)
            let bMissing = sortValueMissing(b, column: sort)
            if aMissing != bMissing { return !aMissing }
            let comparison = compare(a, b, column: sort)
            if comparison == .orderedSame { return a.path < b.path }
            return ascending ? comparison == .orderedAscending : comparison == .orderedDescending
        }
        if limit > 0 { return Array(rows.prefix(limit)) }
        return rows
    }

    private func sortValueMissing(_ row: LibraryRow, column: SortColumn) -> Bool {
        switch column {
        case .title: return false
        case .artist: return row.artist == nil
        case .albumArtist: return row.albumArtist == nil
        case .album: return row.album == nil
        case .trackNo: return row.trackNo == nil
        case .discNo: return row.discNo == nil
        case .year: return row.year == nil
        case .genre: return row.genre == nil
        case .duration: return row.duration == nil
        case .bitrate: return row.bitrate == nil
        case .sampleRate: return row.sampleRate == nil
        case .bpm: return row.bpm == nil
        case .key: return row.key == nil
        }
    }

    private func compare(_ a: LibraryRow, _ b: LibraryRow, column: SortColumn) -> ComparisonResult {
        func text(_ value: String?) -> String { value ?? "\u{ffff}" }
        func numeric(_ value: Double?) -> Double { value ?? .infinity }
        func compareNumbers(_ lhs: Double, _ rhs: Double) -> ComparisonResult {
            if lhs < rhs { return .orderedAscending }
            if lhs > rhs { return .orderedDescending }
            return .orderedSame
        }
        switch column {
        case .title: return text(a.title ?? a.filename).localizedStandardCompare(text(b.title ?? b.filename))
        case .artist: return text(a.artist).localizedStandardCompare(text(b.artist))
        case .albumArtist: return text(a.albumArtist).localizedStandardCompare(text(b.albumArtist))
        case .album: return text(a.album).localizedStandardCompare(text(b.album))
        case .genre: return text(a.genre).localizedStandardCompare(text(b.genre))
        case .key: return text(a.key).localizedStandardCompare(text(b.key))
        case .trackNo: return compareNumbers(numeric(a.trackNo.map(Double.init)), numeric(b.trackNo.map(Double.init)))
        case .discNo: return compareNumbers(numeric(a.discNo.map(Double.init)), numeric(b.discNo.map(Double.init)))
        case .year: return compareNumbers(numeric(a.year.map(Double.init)), numeric(b.year.map(Double.init)))
        case .duration: return compareNumbers(numeric(a.duration), numeric(b.duration))
        case .bitrate: return compareNumbers(numeric(a.bitrate.map(Double.init)), numeric(b.bitrate.map(Double.init)))
        case .sampleRate: return compareNumbers(numeric(a.sampleRate.map(Double.init)), numeric(b.sampleRate.map(Double.init)))
        case .bpm: return compareNumbers(numeric(a.bpm), numeric(b.bpm))
        }
    }

    private func browseRemote(filter: String?, sourceID: UUID? = nil) -> [LibraryRow] {
        let pattern = filter?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let sourceCondition = sourceID == nil ? "" : "r.source_id = ? AND "
        let sql = """
        SELECT 'glowbobbin-jellyfin://' || r.source_id || '/' || r.item_id,
          r.source_id, COALESCE(r.title, r.item_id), r.artist, r.album_artist,
          r.album, r.title, r.track_no, r.disc_no, r.year, r.genre, r.duration,
          COALESCE(r.size, 0), 0, 1, r.bitrate, r.sample_rate, r.channels,
          r.bit_depth, r.codec, NULL, NULL, r.source_id, r.item_id,
          r.album_item_id, r.album_image_tag, r.primary_image_tag
        FROM remote_tracks r
        WHERE \(sourceCondition)(EXISTS (
          SELECT 1 FROM remote_memberships m JOIN remote_libraries l
            ON l.source_id=m.source_id AND l.library_id=m.library_id
          WHERE m.source_id=r.source_id AND m.item_id=r.item_id AND l.enabled=1
        ) OR EXISTS (SELECT 1 FROM remote_saved_items s
          WHERE s.source_id=r.source_id AND s.item_id=r.item_id))
        AND (? = '' OR lower(COALESCE(r.title,'') || ' ' || COALESCE(r.artist,'') || ' ' ||
            COALESCE(r.album_artist,'') || ' ' || COALESCE(r.album,'') || ' ' ||
            COALESCE(r.genre,'')) LIKE '%' || lower(?) || '%');
        """
        let stmt = prepare(sql, on: reader); defer { sqlite3_finalize(stmt) }
        var index: Int32 = 1
        if let sourceID { bindText(stmt, index, sourceID.uuidString); index += 1 }
        bindText(stmt, index, pattern); bindText(stmt, index + 1, pattern)
        return hydrateRows(stmt)
    }

    func remoteRelatedRows(reference: TrackReference, album: String?, artist: String?) -> [LibraryRow] {
        guard case .jellyfin(let sourceID, _) = reference else { return [] }
        return browseRemote(filter: nil).filter { row in
            guard case .jellyfin(let candidate, _) = row.remoteReference,
                  candidate == sourceID else { return false }
            if let album { return row.album == album && (artist == nil || row.albumArtist == artist || row.artist == artist) }
            if let artist { return row.artist == artist || row.albumArtist == artist }
            return false
        }.sorted { a, b in
            if album != nil {
                return (a.discNo ?? 0, a.trackNo ?? 0, a.title ?? "") <
                    (b.discNo ?? 0, b.trackNo ?? 0, b.title ?? "")
            }
            return (a.album ?? "", a.discNo ?? 0, a.trackNo ?? 0) <
                (b.album ?? "", b.discNo ?? 0, b.trackNo ?? 0)
        }
    }

    func count(underRoot root: String) -> Int {
        let stmt = prepare("SELECT COUNT(*) FROM tracks WHERE root=?;", on: reader)
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, root)
        return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int64(stmt, 0)) : 0
    }

    func search(_ query: String, limit: Int) -> [LibraryRow] {
        let match = LibraryQuery.ftsMatch(for: query)
        guard !match.isEmpty else { return [] }
        let sql = """
        SELECT t.path, t.root, t.filename, t.artist, t.album_artist, t.album, t.title,
               t.track_no, t.disc_no, t.year, t.genre, t.duration, t.size, t.mtime, t.tags_read
        FROM track_fts JOIN tracks t ON t.rowid = track_fts.rowid
        WHERE track_fts MATCH ? ORDER BY rank LIMIT ?;
        """
        let stmt = prepare(sql, on: reader); defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, match)
        sqlite3_bind_int(stmt, 2, Int32(min(max(0, limit), Int(Int32.max))))
        return hydrateRows(stmt)
    }

    func stat(path: String) -> (size: Int64, mtime: Int64)? {
        let sql = "SELECT size, mtime FROM tracks WHERE path=?;"
        let stmt = prepare(sql, on: reader); defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, path)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return (sqlite3_column_int64(stmt, 0), sqlite3_column_int64(stmt, 1))
    }

    func paths(underRoot root: String) -> [String] {
        let sql = "SELECT path FROM tracks WHERE root=?;"
        let stmt = prepare(sql, on: reader); defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, root)
        var out: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW { out.append(columnText(stmt, 0) ?? "") }
        return out
    }

    /// Indexed paths and their last observed file stats for the configured
    /// roots. Used by the lightweight changed-files scan, which deliberately
    /// avoids recursively enumerating a network volume.
    func indexedStats(underRoots roots: [String]) -> [(path: String, size: Int64, mtime: Int64)] {
        guard !roots.isEmpty else { return [] }
        let placeholders = Array(repeating: "?", count: roots.count).joined(separator: ",")
        let stmt = prepare("SELECT path, size, mtime FROM tracks WHERE root IN (\(placeholders));", on: reader)
        defer { sqlite3_finalize(stmt) }
        for (index, root) in roots.enumerated() { bindText(stmt, Int32(index + 1), root) }
        var out: [(path: String, size: Int64, mtime: Int64)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append((columnText(stmt, 0) ?? "", sqlite3_column_int64(stmt, 1), sqlite3_column_int64(stmt, 2)))
        }
        return out
    }

    func count() -> Int {
        let stmt = prepare("SELECT COUNT(*) FROM tracks;", on: reader); defer { sqlite3_finalize(stmt) }
        let local = sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int64(stmt, 0)) : 0
        let remote = prepare("""
          SELECT COUNT(*) FROM remote_tracks r WHERE EXISTS (
            SELECT 1 FROM remote_memberships m JOIN remote_libraries l
              ON l.source_id=m.source_id AND l.library_id=m.library_id
            WHERE m.source_id=r.source_id AND m.item_id=r.item_id AND l.enabled=1)
            OR EXISTS (SELECT 1 FROM remote_saved_items s
              WHERE s.source_id=r.source_id AND s.item_id=r.item_id);
          """, on: reader)
        defer { sqlite3_finalize(remote) }
        return local + (sqlite3_step(remote) == SQLITE_ROW ? Int(sqlite3_column_int64(remote, 0)) : 0)
    }

    func deleteRows(underRoot root: String) {
        writeLock.lock(); defer { writeLock.unlock() }
        let stmt = prepare("DELETE FROM tracks WHERE root=?;", on: writeDB)
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, root); stepWrite(stmt)
    }

    /// Prune rows whose `root` is no longer a configured library folder (e.g. a
    /// folder removed outside the app, or stale roots from prior scans). Keeps
    /// the browser showing only the current opt-in library. An empty list clears
    /// the whole index.
    func pruneRoots(keeping roots: [String]) {
        writeLock.lock(); defer { writeLock.unlock() }
        guard !roots.isEmpty else {
            exec("DELETE FROM tracks;", on: writeDB); return
        }
        let placeholders = Array(repeating: "?", count: roots.count).joined(separator: ",")
        let stmt = prepare("DELETE FROM tracks WHERE root NOT IN (\(placeholders));", on: writeDB)
        defer { sqlite3_finalize(stmt) }
        for (i, r) in roots.enumerated() { bindText(stmt, Int32(i + 1), r) }
        stepWrite(stmt)
    }

    // MARK: Jellyfin replica

    func remoteLibraries(sourceID: UUID) -> [RemoteLibrary] {
        let stmt = prepare("""
          SELECT l.library_id, l.name, l.enabled, l.available, l.last_synced,
            (SELECT COUNT(*) FROM remote_memberships m
             WHERE m.source_id=l.source_id AND m.library_id=l.library_id)
          FROM remote_libraries l WHERE l.source_id=? ORDER BY l.name COLLATE NOCASE;
          """, on: reader)
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, sourceID.uuidString)
        var result: [RemoteLibrary] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            result.append(RemoteLibrary(
                sourceID: sourceID, id: columnText(stmt, 0) ?? "",
                name: columnText(stmt, 1) ?? "",
                enabled: sqlite3_column_int(stmt, 2) != 0,
                available: sqlite3_column_int(stmt, 3) != 0,
                lastSynced: columnInt(stmt, 4).map { Date(timeIntervalSince1970: Double($0)) },
                trackCount: Int(sqlite3_column_int64(stmt, 5))))
        }
        return result
    }

    func remoteTrackCount(sourceID: UUID) -> Int {
        let stmt = prepare("""
          SELECT COUNT(*) FROM remote_tracks r WHERE r.source_id=? AND
            (EXISTS (SELECT 1 FROM remote_saved_items s
              WHERE s.source_id=r.source_id AND s.item_id=r.item_id)
             OR EXISTS (SELECT 1 FROM remote_memberships m JOIN remote_libraries l
               ON l.source_id=m.source_id AND l.library_id=m.library_id
               WHERE m.source_id=r.source_id AND m.item_id=r.item_id AND l.enabled=1));
          """, on: reader)
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, sourceID.uuidString)
        return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int64(stmt, 0)) : 0
    }

    /// Refresh names and visibility while retaining the user's selections and
    /// last good replica when a server library temporarily disappears.
    func updateRemoteLibraries(sourceID: UUID, libraries: [JellyfinClient.MusicLibrary]) {
        writeLock.lock(); defer { writeLock.unlock() }
        guard exec("BEGIN IMMEDIATE;", on: writeDB) else { return }
        let missing = prepare("UPDATE remote_libraries SET available=0 WHERE source_id=?;", on: writeDB)
        bindText(missing, 1, sourceID.uuidString)
        let marked = sqlite3_step(missing) == SQLITE_DONE
        sqlite3_finalize(missing)
        let stmt = prepare("""
          INSERT INTO remote_libraries(source_id,library_id,name,available)
          VALUES(?,?,?,1) ON CONFLICT(source_id,library_id)
          DO UPDATE SET name=excluded.name,available=1;
          """, on: writeDB)
        var okay = marked && stmt != nil
        for library in libraries where okay {
            sqlite3_reset(stmt); sqlite3_clear_bindings(stmt)
            bindText(stmt, 1, sourceID.uuidString)
            bindText(stmt, 2, library.id)
            bindText(stmt, 3, library.name)
            okay = sqlite3_step(stmt) == SQLITE_DONE
        }
        sqlite3_finalize(stmt)
        _ = exec(okay ? "COMMIT;" : "ROLLBACK;", on: writeDB)
    }

    func setRemoteLibraryEnabled(sourceID: UUID, libraryID: String, enabled: Bool) {
        writeLock.lock(); defer { writeLock.unlock() }
        let stmt = prepare("""
          UPDATE remote_libraries SET enabled=? WHERE source_id=? AND library_id=?;
          """, on: writeDB)
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, enabled ? 1 : 0)
        bindText(stmt, 2, sourceID.uuidString)
        bindText(stmt, 3, libraryID)
        stepWrite(stmt)
    }

    /// Publish a complete library scan in one SQLite transaction. All network
    /// pages have already succeeded before this is called; a failed write rolls
    /// back both metadata and membership so the old browse view stays intact.
    @discardableResult
    func replaceRemoteLibrary(sourceID: UUID, libraryID: String,
                              items: [JellyfinClient.CatalogItem]) -> Bool {
        writeLock.lock(); defer { writeLock.unlock() }
        guard exec("BEGIN IMMEDIATE;", on: writeDB) else { return false }
        let upsert = prepare(remoteTrackUpsertSQL, on: writeDB)
        let remove = prepare("DELETE FROM remote_memberships WHERE source_id=? AND library_id=?;", on: writeDB)
        let member = prepare("INSERT INTO remote_memberships(source_id,item_id,library_id) VALUES(?,?,?);", on: writeDB)
        let prune = prepare("""
          DELETE FROM remote_tracks WHERE source_id=? AND NOT EXISTS (
            SELECT 1 FROM remote_memberships m WHERE m.source_id=remote_tracks.source_id
              AND m.item_id=remote_tracks.item_id)
            AND NOT EXISTS (SELECT 1 FROM remote_saved_items s
              WHERE s.source_id=remote_tracks.source_id AND s.item_id=remote_tracks.item_id);
          """, on: writeDB)
        let status = prepare("""
          UPDATE remote_libraries SET last_synced=?,available=1
          WHERE source_id=? AND library_id=?;
          """, on: writeDB)
        defer {
            for stmt in [upsert, remove, member, prune, status] { sqlite3_finalize(stmt) }
        }
        var okay = [upsert, remove, member, prune, status].allSatisfy { $0 != nil }
        if okay {
            bindText(remove, 1, sourceID.uuidString)
            bindText(remove, 2, libraryID)
            okay = sqlite3_step(remove) == SQLITE_DONE
        }
        for item in items where okay {
            sqlite3_reset(upsert); sqlite3_clear_bindings(upsert)
            okay = upsertRemoteItem(item, sourceID: sourceID, statement: upsert)
            if okay {
                sqlite3_reset(member); sqlite3_clear_bindings(member)
                bindText(member, 1, sourceID.uuidString)
                bindText(member, 2, item.id)
                bindText(member, 3, libraryID)
                okay = sqlite3_step(member) == SQLITE_DONE
            }
        }
        if okay {
            bindText(prune, 1, sourceID.uuidString)
            okay = sqlite3_step(prune) == SQLITE_DONE
        }
        if okay {
            sqlite3_bind_int64(status, 1, Int64(Date().timeIntervalSince1970))
            bindText(status, 2, sourceID.uuidString)
            bindText(status, 3, libraryID)
            okay = sqlite3_step(status) == SQLITE_DONE
        }
        return exec(okay ? "COMMIT;" : "ROLLBACK;", on: writeDB) && okay
    }

    /// Save selected server results independently of a full library sync.
    @discardableResult
    func saveRemoteItems(sourceID: UUID, items: [JellyfinClient.CatalogItem]) -> Bool {
        writeLock.lock(); defer { writeLock.unlock() }
        guard exec("BEGIN IMMEDIATE;", on: writeDB) else { return false }
        let upsert = prepare(remoteTrackUpsertSQL, on: writeDB)
        let saved = prepare("""
          INSERT OR IGNORE INTO remote_saved_items(source_id,item_id,saved_at)
          VALUES(?,?,?);
          """, on: writeDB)
        defer { sqlite3_finalize(upsert); sqlite3_finalize(saved) }
        var okay = upsert != nil && saved != nil
        for item in items where okay {
            sqlite3_reset(upsert); sqlite3_clear_bindings(upsert)
            okay = upsertRemoteItem(item, sourceID: sourceID, statement: upsert)
            if okay {
                sqlite3_reset(saved); sqlite3_clear_bindings(saved)
                bindText(saved, 1, sourceID.uuidString)
                bindText(saved, 2, item.id)
                sqlite3_bind_int64(saved, 3, Int64(Date().timeIntervalSince1970))
                okay = sqlite3_step(saved) == SQLITE_DONE
            }
        }
        return exec(okay ? "COMMIT;" : "ROLLBACK;", on: writeDB) && okay
    }

    private var remoteTrackUpsertSQL: String { """
          INSERT INTO remote_tracks(source_id,item_id,title,artist,album_artist,album,
            track_no,disc_no,year,genre,duration,size,bitrate,sample_rate,channels,bit_depth,codec,
            album_item_id,album_image_tag,primary_image_tag)
          VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
          ON CONFLICT(source_id,item_id) DO UPDATE SET
            title=excluded.title,artist=excluded.artist,album_artist=excluded.album_artist,
            album=excluded.album,track_no=excluded.track_no,disc_no=excluded.disc_no,
            year=excluded.year,genre=excluded.genre,duration=excluded.duration,
            size=excluded.size,bitrate=excluded.bitrate,sample_rate=excluded.sample_rate,
            channels=excluded.channels,bit_depth=excluded.bit_depth,codec=excluded.codec,
            album_item_id=excluded.album_item_id,album_image_tag=excluded.album_image_tag,
            primary_image_tag=excluded.primary_image_tag;
          """ }

    private func upsertRemoteItem(_ item: JellyfinClient.CatalogItem, sourceID: UUID,
                                  statement: OpaquePointer?) -> Bool {
        let stream = item.mediaSources?.first?.mediaStreams?.first { $0.type?.lowercased() == "audio" }
        bindText(statement, 1, sourceID.uuidString)
        bindText(statement, 2, item.id)
        bindText(statement, 3, item.name)
        bindText(statement, 4, item.artists?.first)
        bindText(statement, 5, item.albumArtist)
        bindText(statement, 6, item.album)
        bindInt(statement, 7, item.indexNumber)
        bindInt(statement, 8, item.parentIndexNumber)
        bindInt(statement, 9, item.productionYear)
        bindText(statement, 10, item.genres?.first)
        bindDouble(statement, 11, item.runTimeTicks.map { Double($0) / 10_000_000 })
        if let size = item.mediaSources?.first?.size { sqlite3_bind_int64(statement, 12, size) }
        else { sqlite3_bind_null(statement, 12) }
        bindInt(statement, 13, stream?.bitRate.map { $0 / 1000 })
        bindInt(statement, 14, stream?.sampleRate)
        bindInt(statement, 15, stream?.channels)
        bindInt(statement, 16, stream?.bitDepth)
        bindText(statement, 17, stream?.codec?.uppercased())
        bindText(statement, 18, item.albumID)
        bindText(statement, 19, item.albumPrimaryImageTag)
        bindText(statement, 20, item.imageTags?["Primary"] ?? nil)
        return sqlite3_step(statement) == SQLITE_DONE
    }

    func containsRemoteItems(_ references: [TrackReference]) -> Bool {
        guard !references.isEmpty else { return false }
        writeLock.lock(); defer { writeLock.unlock() }
        let stmt = prepare("""
            SELECT 1 FROM remote_tracks r WHERE r.source_id=? AND r.item_id=? AND
            (EXISTS (SELECT 1 FROM remote_saved_items s WHERE s.source_id=r.source_id AND s.item_id=r.item_id)
             OR EXISTS (SELECT 1 FROM remote_memberships m JOIN remote_libraries l
                ON l.source_id=m.source_id AND l.library_id=m.library_id
                WHERE m.source_id=r.source_id AND m.item_id=r.item_id AND l.enabled=1)) LIMIT 1;
            """, on: writeDB)
        defer { sqlite3_finalize(stmt) }
        guard stmt != nil else { return false }
        return Set(references).allSatisfy { reference in
            guard case .jellyfin(let source, let item) = reference else { return false }
            sqlite3_reset(stmt); sqlite3_clear_bindings(stmt)
            bindText(stmt, 1, source.uuidString); bindText(stmt, 2, item)
            return sqlite3_step(stmt) == SQLITE_ROW
        }
    }

    /// Removes GlowBobbin references only; never mutates the Jellyfin server.
    @discardableResult
    func removeRemoteItems(_ references: [TrackReference]) -> Bool {
        writeLock.lock(); defer { writeLock.unlock() }
        guard exec("BEGIN IMMEDIATE;", on: writeDB) else { return false }
        var okay = true
        for reference in Set(references) {
            guard case .jellyfin(let sourceID, let itemID) = reference else { continue }
            for table in ["remote_saved_items", "remote_memberships", "remote_tracks"] where okay {
                let stmt = prepare("DELETE FROM \(table) WHERE source_id=? AND item_id=?;", on: writeDB)
                defer { sqlite3_finalize(stmt) }
                bindText(stmt, 1, sourceID.uuidString)
                bindText(stmt, 2, itemID)
                okay = stmt != nil && sqlite3_step(stmt) == SQLITE_DONE
            }
        }
        return exec(okay ? "COMMIT;" : "ROLLBACK;", on: writeDB) && okay
    }

    func deleteRemoteSource(_ sourceID: UUID) {
        writeLock.lock(); defer { writeLock.unlock() }
        guard exec("BEGIN IMMEDIATE;", on: writeDB) else { return }
        for table in ["remote_memberships", "remote_saved_items", "remote_tracks", "remote_libraries"] {
            let stmt = prepare("DELETE FROM \(table) WHERE source_id=?;", on: writeDB)
            bindText(stmt, 1, sourceID.uuidString)
            stepWrite(stmt)
            sqlite3_finalize(stmt)
        }
        exec("COMMIT;", on: writeDB)
    }
}
