// Tests/GlowBobbinTests/LibraryDatabaseV2Tests.swift
import XCTest
import SQLite3
@testable import GlowBobbin

final class LibraryDatabaseV2Tests: XCTestCase {
    private var dbPath: String!
    override func setUp() { super.setUp(); dbPath = NSTemporaryDirectory() + "v2-\(UUID().uuidString).sqlite" }
    override func tearDown() {
        for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: dbPath + s) }
        super.tearDown()
    }

    /// Simulate a Plan-A (v1) DB: create the old schema + a row, user_version=1.
    private func makeV1() {
        var c: OpaquePointer?
        sqlite3_open_v2(dbPath, &c, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil)
        sqlite3_exec(c, "PRAGMA user_version=1;", nil, nil, nil)
        sqlite3_exec(c, """
          CREATE TABLE tracks(path TEXT PRIMARY KEY, root TEXT NOT NULL, filename TEXT NOT NULL,
            artist TEXT, title TEXT, album TEXT, duration REAL, size INTEGER NOT NULL,
            mtime INTEGER NOT NULL, tags_read INTEGER NOT NULL DEFAULT 0, indexed_at INTEGER NOT NULL);
        """, nil, nil, nil)
        sqlite3_exec(c, "INSERT INTO tracks VALUES('/r/a.mp3','/r','a.mp3','Old','T','Al',1,1,1,1,1);", nil, nil, nil)
        sqlite3_close(c)
    }

    func testAdditiveMigrationPreservesRows() {
        makeV1()
        let db = LibraryDatabase(path: dbPath)!    // opening runs migration
        // The old row and its tag values survive the migration...
        let hits = db.search("Old", limit: 10)
        XCTAssertEqual(hits.first?.artist, "Old")
        XCTAssertEqual(hits.first?.title, "T")
        // ...but v3 deliberately marks it unread so the scanner backfills the
        // new bitrate/BPM/key columns, which v2 rows have no values for.
        XCTAssertEqual(hits.first?.tagsRead, 0)
    }

    func testApplyTagsWritesFullSetAndFTS() {
        let db = LibraryDatabase(path: dbPath)!
        db.upsert(LibraryRow(path: "/r/x.mp3", root: "/r", filename: "x.mp3", artist: nil,
            albumArtist: nil, album: nil, title: "x", trackNo: nil, discNo: nil, year: nil,
            genre: nil, duration: nil, size: 1, mtime: 1, tagsRead: 0))
        db.applyTags(path: "/r/x.mp3", tags: AudioTags(artist: "Miles", title: "So What",
            album: "Kind of Blue", albumArtist: "Miles Davis", trackNo: 1, discNo: 1, year: 1959,
            genre: "Jazz", duration: 545))
        let hits = db.search("miles", limit: 10)
        XCTAssertEqual(hits.first?.albumArtist, "Miles Davis")
        XCTAssertEqual(hits.first?.year, 1959)
        XCTAssertEqual(hits.first?.tagsRead, 1)
    }

    func testMarkFailedAndUntagged() {
        let db = LibraryDatabase(path: dbPath)!
        db.upsert(LibraryRow(path: "/r/a.mp3", root: "/r", filename: "a.mp3", artist: nil,
            albumArtist: nil, album: nil, title: "a", trackNo: nil, discNo: nil, year: nil,
            genre: nil, duration: nil, size: 1, mtime: 1, tagsRead: 0))
        XCTAssertEqual(db.untaggedPaths(limit: 10), ["/r/a.mp3"])
        db.markFailed(path: "/r/a.mp3")
        XCTAssertTrue(db.untaggedPaths(limit: 10).isEmpty)   // -1 is not untagged
    }
}

/// Schema v3: technical/DJ columns, and browsing a whole library rather than
/// silently truncating it.
final class LibraryDatabaseV3Tests: XCTestCase {
    private var dbPath: String!
    private var db: LibraryDatabase!

    override func setUp() {
        super.setUp()
        dbPath = NSTemporaryDirectory() + "v3-\(UUID().uuidString).sqlite"
        db = LibraryDatabase(path: dbPath)
    }

    override func tearDown() {
        db = nil
        for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: dbPath + s) }
        super.tearDown()
    }

    @discardableResult
    private func insert(_ name: String) -> String {
        let path = "/m/\(name).mp3"
        db.upsert(LibraryRow(path: path, root: "/m", filename: "\(name).mp3",
                             artist: nil, albumArtist: nil, album: nil, title: nil,
                             trackNo: nil, discNo: nil, year: nil, genre: nil,
                             duration: nil, size: 1, mtime: 1, tagsRead: 0))
        return path
    }

    func testStoresAndReadsTechnicalFields() {
        let path = insert("a")
        var tags = AudioTags()
        tags.title = "A"
        tags.bitrate = 320
        tags.sampleRate = 44100
        tags.channels = 2
        tags.bitDepth = 16
        tags.codec = "FLAC"
        tags.bpm = 128.5
        tags.key = "8A"
        db.applyTags(path: path, tags: tags)

        let row = db.browse(sort: .title, ascending: true, filter: nil, limit: 0).first
        XCTAssertEqual(row?.bitrate, 320)
        XCTAssertEqual(row?.sampleRate, 44100)
        XCTAssertEqual(row?.channels, 2)
        XCTAssertEqual(row?.bitDepth, 16)
        XCTAssertEqual(row?.codec, "FLAC")
        XCTAssertEqual(row?.bpm ?? 0, 128.5, accuracy: 0.001)
        XCTAssertEqual(row?.key, "8A")
    }

    /// The Library capped at 5000 rows, so a 21k library stopped mid-alphabet
    /// while the header still claimed the full count.
    func testLimitZeroReturnsEverything() {
        for i in 0..<120 { insert(String(format: "t%03d", i)) }
        XCTAssertEqual(db.browse(sort: .title, ascending: true, filter: nil, limit: 0).count, 120)
        XCTAssertEqual(db.browse(sort: .title, ascending: true, filter: nil, limit: 10).count, 10)
    }

    func testSortsByTheNewColumns() {
        for (name, bpm) in [("a", 90.0), ("b", 174.0), ("c", 128.0)] {
            let path = insert(name)
            var tags = AudioTags()
            tags.title = name
            tags.bpm = bpm
            db.applyTags(path: path, tags: tags)
        }
        let ascending = db.browse(sort: .bpm, ascending: true, filter: nil, limit: 0)
            .compactMap { $0.bpm }
        XCTAssertEqual(ascending, [90, 128, 174])
    }
}

/// The v3 columns need backfilling, not just adding: the scanner only visits
/// `tags_read=0`, so already-tagged rows would keep blank BPM/bitrate forever.
final class LibraryDatabaseV3BackfillTests: XCTestCase {
    private var dbPath: String!

    override func setUp() {
        super.setUp()
        dbPath = NSTemporaryDirectory() + "v3b-\(UUID().uuidString).sqlite"
    }

    override func tearDown() {
        for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: dbPath + s) }
        super.tearDown()
    }

    /// Build a v2 database with a fully-tagged row, then open it (running the
    /// v3 migration) and confirm the row is queued for re-reading.
    func testMigrationMarksTaggedRowsForReTagging() {
        var c: OpaquePointer?
        sqlite3_open_v2(dbPath, &c, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil)
        sqlite3_exec(c, "PRAGMA user_version=2;", nil, nil, nil)
        sqlite3_exec(c, """
          CREATE TABLE tracks(path TEXT PRIMARY KEY, root TEXT NOT NULL, filename TEXT NOT NULL,
            artist TEXT, title TEXT, album TEXT, duration REAL, size INTEGER NOT NULL,
            mtime INTEGER NOT NULL, tags_read INTEGER NOT NULL DEFAULT 0, indexed_at INTEGER NOT NULL,
            album_artist TEXT, track_no INTEGER, disc_no INTEGER, year INTEGER, genre TEXT);
        """, nil, nil, nil)
        // tags_read=1: already tagged under v2, so it would otherwise be skipped.
        sqlite3_exec(c, "INSERT INTO tracks VALUES('/r/a.mp3','/r','a.mp3','A','T','Al',1,1,1,1,1,NULL,NULL,NULL,NULL,NULL);",
                     nil, nil, nil)
        sqlite3_close(c)

        let db = LibraryDatabase(path: dbPath)!
        XCTAssertEqual(db.untaggedPaths(limit: 10), ["/r/a.mp3"],
                       "v3 must queue existing rows so the new columns get filled")
        // And the row itself survives the migration.
        XCTAssertEqual(db.browse(sort: .title, ascending: true, filter: nil, limit: 0).count, 1)
    }
}

/// "Play Album" / "Play Artist" need exact, correctly ordered lookups.
final class LibraryAlbumArtistQueryTests: XCTestCase {
    private var dbPath: String!
    private var db: LibraryDatabase!

    override func setUp() {
        super.setUp()
        dbPath = NSTemporaryDirectory() + "aa-\(UUID().uuidString).sqlite"
        db = LibraryDatabase(path: dbPath)
    }

    override func tearDown() {
        db = nil
        for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: dbPath + s) }
        super.tearDown()
    }

    private func add(_ name: String, artist: String?, album: String?,
                     disc: Int? = nil, track: Int? = nil) {
        let path = "/m/\(name).mp3"
        db.upsert(LibraryRow(path: path, root: "/m", filename: "\(name).mp3",
                             artist: artist, albumArtist: nil, album: album, title: name,
                             trackNo: track, discNo: disc, year: nil, genre: nil,
                             duration: nil, size: 1, mtime: 1, tagsRead: 1))
    }

    func testAlbumTracksComeBackInDiscThenTrackOrder() {
        add("d2t1", artist: "A", album: "Rec", disc: 2, track: 1)
        add("d1t2", artist: "A", album: "Rec", disc: 1, track: 2)
        add("d1t1", artist: "A", album: "Rec", disc: 1, track: 1)
        let titles = db.rows(album: "Rec", artist: "A").compactMap { $0.title }
        XCTAssertEqual(titles, ["d1t1", "d1t2", "d2t1"])
    }

    /// Two artists can both have a "Greatest Hits"; they must not merge.
    func testIdenticallyNamedAlbumsStaySeparate() {
        add("x", artist: "A", album: "Greatest Hits", track: 1)
        add("y", artist: "B", album: "Greatest Hits", track: 1)
        XCTAssertEqual(db.rows(album: "Greatest Hits", artist: "A").compactMap { $0.title }, ["x"])
        XCTAssertEqual(db.rows(album: "Greatest Hits", artist: nil).count, 2)
    }

    func testArtistTracksGroupByAlbum() {
        add("b1", artist: "A", album: "Beta", track: 1)
        add("a2", artist: "A", album: "Alpha", track: 2)
        add("a1", artist: "A", album: "Alpha", track: 1)
        add("other", artist: "Z", album: "Zed", track: 1)
        XCTAssertEqual(db.rows(artist: "A").compactMap { $0.title }, ["a1", "a2", "b1"])
    }

    func testUnknownAlbumOrArtistIsEmpty() {
        add("x", artist: "A", album: "Rec", track: 1)
        XCTAssertTrue(db.rows(album: "Nope", artist: "A").isEmpty)
        XCTAssertTrue(db.rows(artist: "Nobody").isEmpty)
    }
}
