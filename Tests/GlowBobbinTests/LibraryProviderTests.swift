// Tests/GlowBobbinTests/LibraryProviderTests.swift
import XCTest
@testable import GlowBobbin

final class LibraryProviderTests: XCTestCase {
    private var dbPath: String!
    private var db: LibraryDatabase!

    override func setUp() {
        super.setUp()
        dbPath = NSTemporaryDirectory() + "prov-\(UUID().uuidString).sqlite"
        db = LibraryDatabase(path: dbPath)
    }
    override func tearDown() {
        db = nil
        for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: dbPath + s) }
        super.tearDown()
    }

    func testSearchReturnsSongResults() async {
        db.upsert(LibraryRow(path: "/root/back.mp3", root: "/root", filename: "back in black.mp3",
                             artist: nil, albumArtist: nil, album: nil, title: "back in black",
                             trackNo: nil, discNo: nil, year: nil, genre: nil,
                             duration: nil, size: 1, mtime: 1, tagsRead: 0))
        let provider = LibraryProvider(database: db)
        let results = await provider.search("black", kinds: [.song])
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.provider, .library)
        XCTAssertEqual(results.first?.ref.handle, "/root/back.mp3")
    }

    func testSearchIgnoredWhenSongKindNotRequested() async {
        db.upsert(LibraryRow(path: "/root/a.mp3", root: "/root", filename: "a.mp3",
                             artist: nil, albumArtist: nil, album: nil, title: "a",
                             trackNo: nil, discNo: nil, year: nil, genre: nil,
                             duration: nil, size: 1, mtime: 1, tagsRead: 0))
        let provider = LibraryProvider(database: db)
        let results = await provider.search("a", kinds: [.album])
        XCTAssertTrue(results.isEmpty)
    }

    func testTracksForEnrichesDBAndTrack() async {
        db.upsert(LibraryRow(path: "/root/a.mp3", root: "/root", filename: "track01.mp3",
                             artist: nil, albumArtist: nil, album: nil, title: "track01",
                             trackNo: nil, discNo: nil, year: nil, genre: nil,
                             duration: nil, size: 1, mtime: 1, tagsRead: 0))
        let fakeReader: TagReader = { _ in
            AudioTags(artist: "Real Artist", title: "Real Title", album: "Real Album", duration: 210)
        }
        let provider = LibraryProvider(database: db, tagReader: fakeReader)
        let tracks = await provider.tracks(for: ProviderItemRef(provider: .library, handle: "/root/a.mp3"))

        XCTAssertEqual(tracks.count, 1)
        XCTAssertEqual(tracks.first?.taggedArtist, "Real Artist")
        // DB row enriched + searchable by the new artist:
        XCTAssertEqual(db.search("real", limit: 10).first?.artist, "Real Artist")
        XCTAssertEqual(db.search("real", limit: 10).first?.tagsRead, 1)
    }
}
