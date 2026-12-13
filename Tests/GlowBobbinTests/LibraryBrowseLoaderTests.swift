import XCTest
@testable import GlowBobbin

final class LibraryBrowseLoaderTests: XCTestCase {
    func testPreparesGallerySnapshotFromSelectedSource() async throws {
        let path = NSTemporaryDirectory() + "browse-loader-\(UUID().uuidString).sqlite"
        defer {
            for suffix in ["", "-wal", "-shm"] {
                try? FileManager.default.removeItem(atPath: path + suffix)
            }
        }
        let db = try XCTUnwrap(LibraryDatabase(path: path))
        db.upsert(LibraryRow(path: "/music/a.mp3", root: "/music", filename: "a.mp3",
            artist: "Local Artist", albumArtist: nil, album: "Local Album", title: "A",
            trackNo: 1, discNo: nil, year: nil, genre: nil, duration: nil,
            size: 1, mtime: 1, tagsRead: 1))
        let sourceID = UUID()
        let item = try JSONDecoder().decode([JellyfinClient.CatalogItem].self,
            from: Data("[{\"Id\":\"remote\",\"Name\":\"B\",\"Artists\":[\"Remote Artist\"],\"Album\":\"Remote Album\"}]".utf8))
        XCTAssertTrue(db.saveRemoteItems(sourceID: sourceID, items: item))

        let loader = LibraryBrowseLoader(database: db)
        let result = await loader.load(LibraryBrowseRequest(sort: .title, ascending: true,
            filter: nil, source: .jellyfin(sourceID), galleryQuery: "Remote",
            viewMode: .artists))
        XCTAssertEqual(result?.rows.map(\.title), ["B"])
        XCTAssertEqual(result?.gallery?.artists.map(\.name), ["Remote Artist"])
        XCTAssertEqual(result?.gallery?.albums.map(\.title), ["Remote Album"])
    }
}
