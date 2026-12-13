// Tests/GlowBobbinTests/LibraryDatabaseTests.swift
import XCTest
import AppKit
@testable import GlowBobbin

final class LibraryDatabaseTests: XCTestCase {
    private var dbPath: String!
    private var db: LibraryDatabase!

    override func setUp() {
        super.setUp()
        dbPath = NSTemporaryDirectory() + "libdb-\(UUID().uuidString).sqlite"
        db = LibraryDatabase(path: dbPath)
    }
    override func tearDown() {
        db = nil
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: dbPath + suffix) }
        super.tearDown()
    }

    private func row(_ path: String, filename: String, artist: String? = nil, title: String? = nil) -> LibraryRow {
        LibraryRow(path: path, root: "/root", filename: filename, artist: artist,
                   albumArtist: nil, album: nil, title: title, trackNo: nil, discNo: nil,
                   year: nil, genre: nil, duration: nil, size: 10, mtime: 100, tagsRead: 0)
    }

    func testUpsertAndSearchByFilename() {
        db.upsert(row("/root/a.mp3", filename: "back in black.mp3"))
        let hits = db.search("black", limit: 10)
        XCTAssertEqual(hits.map(\.path), ["/root/a.mp3"])
    }

    func testUpsertReplacesOnSamePath() {
        db.upsert(row("/root/a.mp3", filename: "one.mp3"))
        db.upsert(row("/root/a.mp3", filename: "two.mp3"))
        XCTAssertEqual(db.count(), 1)
        XCTAssertEqual(db.search("two", limit: 10).count, 1)
        XCTAssertTrue(db.search("one", limit: 10).isEmpty)
    }

    func testApplyTagsEnrichesAndIsSearchable() {
        db.upsert(row("/root/a.mp3", filename: "track01.mp3"))
        db.applyTags(path: "/root/a.mp3", artist: "AC/DC", title: "Back In Black", album: "Back In Black", duration: 255)
        let hits = db.search("ac", limit: 10)   // "ac" prefix token matches "AC" in "AC/DC"
        XCTAssertEqual(hits.first?.artist, "AC/DC")
        XCTAssertEqual(hits.first?.tagsRead, 1)
        XCTAssertEqual(hits.first?.duration, 255)
    }

    func testDeleteRemovesFromIndex() {
        db.upsert(row("/root/a.mp3", filename: "gone.mp3"))
        db.delete(path: "/root/a.mp3")
        XCTAssertEqual(db.count(), 0)
        XCTAssertTrue(db.search("gone", limit: 10).isEmpty)
    }

    func testStatAndPathsUnderRoot() {
        db.upsert(row("/root/a.mp3", filename: "a.mp3"))
        XCTAssertEqual(db.stat(path: "/root/a.mp3")?.mtime, 100)
        XCTAssertEqual(db.paths(underRoot: "/root"), ["/root/a.mp3"])
        XCTAssertNil(db.stat(path: "/root/missing.mp3"))
    }

    func testRemoteLibrarySelectionAndMembershipKeepStableIdentity() throws {
        let sourceID = UUID()
        let libraries = try JSONDecoder().decode([JellyfinClient.MusicLibrary].self, from: Data("""
          [{"Id":"one","Name":"Music","CollectionType":"music"},
           {"Id":"two","Name":"Favorites","CollectionType":"music"}]
          """.utf8))
        let items = try JSONDecoder().decode([JellyfinClient.CatalogItem].self, from: Data("""
          [{"Id":"abc123","Name":"Remote Song","Artists":["Artist"],
            "Album":"Record","AlbumId":"album456","AlbumPrimaryImageTag":"cover-v2",
            "ImageTags":{"Primary":"song-v1"},"IndexNumber":4,"RunTimeTicks":1200000000}]
          """.utf8))
        db.updateRemoteLibraries(sourceID: sourceID, libraries: libraries)
        XCTAssertEqual(db.remoteLibraries(sourceID: sourceID).count, 2)
        XCTAssertEqual(db.count(), 0)
        db.setRemoteLibraryEnabled(sourceID: sourceID, libraryID: "one", enabled: true)
        XCTAssertTrue(db.replaceRemoteLibrary(sourceID: sourceID, libraryID: "one", items: items))
        let first = db.browse(sort: .title, ascending: true, filter: "Remote", limit: 0)
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(first.first?.remoteReference,
                       .jellyfin(sourceID: sourceID, itemID: "abc123"))
        XCTAssertEqual(first.first?.duration, 120)
        XCTAssertEqual(first.first?.albumItemID, "album456")
        XCTAssertEqual(first.first?.albumImageTag, "cover-v2")
        XCTAssertEqual(first.first?.primaryImageTag, "song-v1")

        db.setRemoteLibraryEnabled(sourceID: sourceID, libraryID: "two", enabled: true)
        XCTAssertTrue(db.replaceRemoteLibrary(sourceID: sourceID, libraryID: "two", items: items))
        XCTAssertEqual(db.count(), 1) // Same item in two libraries.
        XCTAssertTrue(db.replaceRemoteLibrary(sourceID: sourceID, libraryID: "one", items: []))
        XCTAssertEqual(db.count(), 1) // Moving libraries keeps identity.
        db.setRemoteLibraryEnabled(sourceID: sourceID, libraryID: "two", enabled: false)
        XCTAssertEqual(db.count(), 0)
        db.deleteRemoteSource(sourceID)
        XCTAssertTrue(db.remoteLibraries(sourceID: sourceID).isEmpty)
    }

    func testRemoveRemoteItemsIsScopedAndCanBeAddedAgain() throws {
        let source = UUID(), otherSource = UUID()
        let items = try JSONDecoder().decode([JellyfinClient.CatalogItem].self, from: Data("""
          [{"Id":"one","Name":"One"},{"Id":"two","Name":"Two"}]
          """.utf8))
        XCTAssertTrue(db.saveRemoteItems(sourceID: source, items: items))
        XCTAssertTrue(db.saveRemoteItems(sourceID: otherSource, items: items))
        XCTAssertTrue(db.removeRemoteItems([.jellyfin(sourceID: source, itemID: "one")]))
        XCTAssertEqual(db.count(), 3)
        XCTAssertFalse(db.containsRemoteItems(items.map { .jellyfin(sourceID: source, itemID: $0.id) }))
        XCTAssertTrue(db.containsRemoteItems([.jellyfin(sourceID: source, itemID: "two")]))
        XCTAssertFalse(db.containsRemoteItems([]))
        XCTAssertEqual(db.browse(sort: .title, ascending: true, filter: "", limit: 0)
            .filter { $0.remoteReference == .jellyfin(sourceID: source, itemID: "one") }.count, 0)
        XCTAssertTrue(db.saveRemoteItems(sourceID: source, items: items))
        XCTAssertEqual(db.count(), 4)
        XCTAssertTrue(db.containsRemoteItems(items.map { .jellyfin(sourceID: source, itemID: $0.id) }))
        XCTAssertTrue(db.removeRemoteItems(items.map { .jellyfin(sourceID: source, itemID: $0.id) }))
        XCTAssertEqual(db.count(), 2)
    }

    func testSavedRemoteSearchResultSurvivesLibrarySelectionAndResync() throws {
        let sourceID = UUID()
        let items = try JSONDecoder().decode([JellyfinClient.CatalogItem].self, from: Data("""
          [{"Id":"song1","Name":"Search Song","Artists":["Singer"],"Album":"Record"}]
          """.utf8))
        XCTAssertTrue(db.saveRemoteItems(sourceID: sourceID, items: items))
        XCTAssertEqual(db.count(), 1)
        XCTAssertEqual(db.browse(sort: .title, ascending: true, filter: "Search Song", limit: 0)
            .first?.remoteReference, .jellyfin(sourceID: sourceID, itemID: "song1"))

        let libraries = try JSONDecoder().decode([JellyfinClient.MusicLibrary].self, from: Data("""
          [{"Id":"music1","Name":"Music","CollectionType":"music"}]
          """.utf8))
        db.updateRemoteLibraries(sourceID: sourceID, libraries: libraries)
        db.setRemoteLibraryEnabled(sourceID: sourceID, libraryID: "music1", enabled: true)
        XCTAssertTrue(db.replaceRemoteLibrary(sourceID: sourceID, libraryID: "music1", items: items))
        XCTAssertEqual(db.count(), 1)
        XCTAssertTrue(db.replaceRemoteLibrary(sourceID: sourceID, libraryID: "music1", items: []))
        db.setRemoteLibraryEnabled(sourceID: sourceID, libraryID: "music1", enabled: false)
        XCTAssertEqual(db.count(), 1)
        db.deleteRemoteSource(sourceID)
        XCTAssertEqual(db.count(), 0)
    }

    func testBrowseSourceFiltersBeforeReturningRows() throws {
        let firstSource = UUID()
        let secondSource = UUID()
        db.upsert(row("/root/local.mp3", filename: "local.mp3", title: "Local"))
        let first = try JSONDecoder().decode([JellyfinClient.CatalogItem].self,
            from: Data("[{\"Id\":\"one\",\"Name\":\"Remote One\"}]".utf8))
        let second = try JSONDecoder().decode([JellyfinClient.CatalogItem].self,
            from: Data("[{\"Id\":\"two\",\"Name\":\"Remote Two\"}]".utf8))
        XCTAssertTrue(db.saveRemoteItems(sourceID: firstSource, items: first))
        XCTAssertTrue(db.saveRemoteItems(sourceID: secondSource, items: second))

        func titles(_ source: LibraryBrowseSource) -> [String] {
            db.browse(sort: .title, ascending: true, filter: nil, limit: 0,
                      source: source).compactMap(\.title)
        }
        XCTAssertEqual(titles(.all), ["Local", "Remote One", "Remote Two"])
        XCTAssertEqual(titles(.local), ["Local"])
        XCTAssertEqual(titles(.jellyfin(firstSource)), ["Remote One"])
        XCTAssertEqual(titles(.jellyfin(secondSource)), ["Remote Two"])
        XCTAssertEqual(db.browse(sort: .title, ascending: true, filter: "Two", limit: 0,
                                 source: .jellyfin(firstSource)).count, 0)
    }

    func testSavedRemoteSongCanBeDraggedIntoPlaylistWithTitle() throws {
        let sourceID = UUID()
        let items = try JSONDecoder().decode([JellyfinClient.CatalogItem].self, from: Data("""
          [{"Id":"song1","Name":"Search Song","Artists":["Singer"],"RunTimeTicks":900000000}]
          """.utf8))
        XCTAssertTrue(db.saveRemoteItems(sourceID: sourceID, items: items))
        let row = try XCTUnwrap(db.browse(sort: .title, ascending: true, filter: nil, limit: 0).first)
        let board = NSPasteboard(name: NSPasteboard.Name("library-drag-test-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        XCTAssertTrue(board.writeObjects([try XCTUnwrap(LibraryDraggedTrack(row: row).pasteboardItem())]))
        let dragged = try XCTUnwrap(LibraryDraggedTrack.read(from: board).first)
        let track = try XCTUnwrap(dragged.track)
        XCTAssertEqual(track.reference, .jellyfin(sourceID: sourceID, itemID: "song1"))
        XCTAssertEqual(track.displayTitle, "Singer - Search Song")
        XCTAssertEqual(track.duration, 90)
    }
}
