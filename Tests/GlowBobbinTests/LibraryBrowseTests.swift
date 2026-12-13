// Tests/GlowBobbinTests/LibraryBrowseTests.swift
import XCTest
@testable import GlowBobbin

final class LibraryBrowseTests: XCTestCase {
    private var dbPath: String!; private var db: LibraryDatabase!
    override func setUp() { super.setUp(); dbPath = NSTemporaryDirectory()+"br-\(UUID().uuidString).sqlite"; db = LibraryDatabase(path: dbPath) }
    override func tearDown() { db = nil; for s in ["","-wal","-shm"] { try? FileManager.default.removeItem(atPath: dbPath+s) }; super.tearDown() }

    private func seed() {
        func r(_ p: String, artist: String, title: String, year: Int) -> LibraryRow {
            LibraryRow(path: p, root: "/r", filename: (p as NSString).lastPathComponent, artist: artist,
                albumArtist: artist, album: "Al", title: title, trackNo: nil, discNo: nil, year: year,
                genre: nil, duration: nil, size: 1, mtime: 1, tagsRead: 1)
        }
        db.upsert(r("/r/b.mp3", artist: "Beck", title: "Loser", year: 1994))
        db.upsert(r("/r/a.mp3", artist: "ABBA", title: "SOS", year: 1975))
    }
    func testSortByArtistAscending() {
        seed()
        let rows = db.browse(sort: .artist, ascending: true, filter: nil, limit: 100)
        XCTAssertEqual(rows.map(\.artist), ["ABBA", "Beck"])
    }
    func testSortByYearDescending() {
        seed()
        let rows = db.browse(sort: .year, ascending: false, filter: nil, limit: 100)
        XCTAssertEqual(rows.first?.year, 1994)
    }
    func testFilterUsesFTS() {
        seed()
        let rows = db.browse(sort: .artist, ascending: true, filter: "sos", limit: 100)
        XCTAssertEqual(rows.map(\.title), ["SOS"])
    }
    func testSortColumnAllCasesIncludesDiscNoAndDuration() {
        XCTAssertTrue(SortColumn.allCases.contains(.discNo))
        XCTAssertTrue(SortColumn.allCases.contains(.duration))
        XCTAssertGreaterThanOrEqual(SortColumn.allCases.count, 9)
    }
    func testSortByDurationAscending() {
        func r(_ p: String, duration: Double) -> LibraryRow {
            LibraryRow(path: p, root: "/r", filename: (p as NSString).lastPathComponent,
                artist: nil, albumArtist: nil, album: nil, title: p, trackNo: nil, discNo: nil,
                year: nil, genre: nil, duration: duration, size: 1, mtime: 1, tagsRead: 1)
        }
        db.upsert(r("/r/long.mp3", duration: 300.0))
        db.upsert(r("/r/short.mp3", duration: 90.0))
        db.upsert(r("/r/mid.mp3", duration: 180.0))
        let rows = db.browse(sort: .duration, ascending: true, filter: nil, limit: 100)
        let durations = rows.compactMap(\.duration)
        XCTAssertEqual(durations, [90.0, 180.0, 300.0])
    }
    func testCountUnderRoot() {
        seed()
        XCTAssertEqual(db.count(underRoot: "/r"), 2)
        XCTAssertEqual(db.count(underRoot: "/other"), 0)
    }
    func testDeleteRowsUnderRootIsExactMatch() {
        func r(_ path: String, root: String) -> LibraryRow {
            LibraryRow(path: path, root: root, filename: "f.mp3", artist: nil, albumArtist: nil, album: nil,
                title: "f", trackNo: nil, discNo: nil, year: nil, genre: nil, duration: nil, size: 1, mtime: 1, tagsRead: 0)
        }
        db.upsert(r("/r/a.mp3", root: "/r"))
        db.upsert(r("/r2/b.mp3", root: "/r2"))
        db.deleteRows(underRoot: "/r")
        XCTAssertEqual(db.count(underRoot: "/r"), 0)
        XCTAssertEqual(db.count(underRoot: "/r2"), 1)
    }

    func testPruneRootsKeepsOnlyConfigured() {
        func r(_ path: String, root: String) -> LibraryRow {
            LibraryRow(path: path, root: root, filename: "f.mp3", artist: nil, albumArtist: nil, album: nil,
                title: "f", trackNo: nil, discNo: nil, year: nil, genre: nil, duration: nil, size: 1, mtime: 1, tagsRead: 0)
        }
        db.upsert(r("/keep/a.mp3", root: "/keep"))
        db.upsert(r("/stale/b.mp3", root: "/stale"))
        db.pruneRoots(keeping: ["/keep"])
        XCTAssertEqual(db.count(underRoot: "/keep"), 1)
        XCTAssertEqual(db.count(underRoot: "/stale"), 0)   // orphaned root pruned
        db.pruneRoots(keeping: [])                          // empty -> clears all
        XCTAssertEqual(db.count(), 0)
    }

    func testNullTagsSortLastEvenAscending() {
        func r(_ p: String, artist: String?) -> LibraryRow {
            LibraryRow(path: p, root: "/r", filename: (p as NSString).lastPathComponent, artist: artist,
                albumArtist: nil, album: nil, title: p, trackNo: nil, discNo: nil, year: nil,
                genre: nil, duration: nil, size: 1, mtime: 1, tagsRead: 1)
        }
        db.upsert(r("/r/tagged.mp3", artist: "Zebra"))
        db.upsert(r("/r/untagged.mp3", artist: nil))
        // The null-artist row must sink below the tagged one even ascending.
        let asc = db.browse(sort: .artist, ascending: true, filter: nil, limit: 100)
        XCTAssertEqual(asc.map(\.filename), ["tagged.mp3", "untagged.mp3"])
    }

    // A tag like "3000000000" (AudioTagParse.leadingInt) overflows Int32 and
    // used to trap in bindInt. Bind/read must be 64-bit and round-trip clean.
    func testLargeTrackNoRoundTripsWithout32BitTrap() {
        let big = 3_000_000_000
        db.upsert(LibraryRow(path: "/r/zzztrack.mp3", root: "/r", filename: "zzztrack.mp3",
            artist: "A", albumArtist: "A", album: "Al", title: "Big", trackNo: big,
            discNo: big, year: big, genre: nil, duration: nil, size: 1, mtime: 1, tagsRead: 1))

        // Read back via browse (no crash, exact round-trip).
        let browsed = db.browse(sort: .title, ascending: true, filter: nil, limit: 100)
            .first { $0.path == "/r/zzztrack.mp3" }
        XCTAssertEqual(browsed?.trackNo, 3_000_000_000)
        XCTAssertEqual(browsed?.discNo, 3_000_000_000)
        XCTAssertEqual(browsed?.year, 3_000_000_000)

        // And via the FTS-backed search path.
        let searched = db.search("zzztrack", limit: 10).first
        XCTAssertEqual(searched?.trackNo, 3_000_000_000)
    }

    // applyTags(path:tags:) must also bind a large tag value without trapping.
    func testApplyTagsLargeTrackNoRoundTrips() {
        db.upsert(LibraryRow(path: "/r/apply.mp3", root: "/r", filename: "apply.mp3",
            artist: nil, albumArtist: nil, album: nil, title: nil, trackNo: nil, discNo: nil,
            year: nil, genre: nil, duration: nil, size: 1, mtime: 1, tagsRead: 0))
        db.applyTags(path: "/r/apply.mp3", tags: AudioTags(artist: "A", title: "Apply",
            album: nil, albumArtist: nil, trackNo: 3_000_000_000, discNo: nil, year: nil,
            genre: nil, duration: nil))
        let row = db.browse(sort: .title, ascending: true, filter: nil, limit: 100)
            .first { $0.path == "/r/apply.mp3" }
        XCTAssertEqual(row?.trackNo, 3_000_000_000)
    }
}
