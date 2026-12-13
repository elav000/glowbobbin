import XCTest
@testable import GlowBobbin

final class LibraryGroupingTests: XCTestCase {
    private func row(_ path: String, artist: String, albumArtist: String?,
                     album: String?, title: String, track: Int) -> LibraryRow {
        LibraryRow(path: path, root: "/music", filename: (path as NSString).lastPathComponent,
                   artist: artist, albumArtist: albumArtist, album: album, title: title,
                   trackNo: track, discNo: 1, year: 2020, genre: nil, duration: 120,
                   size: 1, mtime: 1, tagsRead: 1)
    }

    func testAlbumArtistGroupingAndDiscOrderPreserveTracks() {
        let rows = [
            row("/music/second.mp3", artist: "Guest", albumArtist: "Band", album: "Record",
                title: "Second", track: 2),
            row("/music/first.mp3", artist: "Band", albumArtist: "Band", album: "Record",
                title: "First", track: 1),
            row("/music/other.mp3", artist: "Other", albumArtist: nil, album: "Record",
                title: "Other", track: 1)
        ]
        let albums = LibraryGrouping.albums(from: rows)
        XCTAssertEqual(albums.count, 2)
        let band = albums.first { $0.artist == "Band" }
        XCTAssertEqual(band?.tracks.map(\.title), ["First", "Second"])
        XCTAssertEqual(LibraryGrouping.artists(from: albums).first { $0.name == "Band" }?
            .tracks.map(\.path), ["/music/first.mp3", "/music/second.mp3"])
    }

    func testDiscSuffixesMergeAndPartitionWithoutLosingReferences() {
        var first = row("/1", artist: "John Williams", albumArtist: nil,
                        album: "Hook: The Ultimate Edition (Disc 1)", title: "First", track: 1)
        var second = row("/2", artist: "John Williams", albumArtist: nil,
                         album: "Hook: The Ultimate Edition - CD 2", title: "Second", track: 1)
        var third = row("/3", artist: "John Williams", albumArtist: nil,
                        album: "Hook: The Ultimate Edition [Disc 3]", title: "Third", track: 1)
        first.discNo = nil
        second.discNo = nil
        third.discNo = 3
        let albums = LibraryGrouping.albums(from: [third, second, first])
        XCTAssertEqual(albums.count, 1)
        XCTAssertEqual(albums[0].title, "Hook: The Ultimate Edition")
        XCTAssertEqual(albums[0].discs.map(\.number), [1, 2, 3])
        XCTAssertEqual(albums[0].tracks.map(\.path), ["/1", "/2", "/3"])
        XCTAssertEqual(LibraryGrouping.albumTitle("Hook (Deluxe Edition)"), "Hook (Deluxe Edition)")
        XCTAssertEqual(LibraryGrouping.albumTitle("Hook"), "Hook")
    }

    func testDescriptiveDiscSubtitlesRequireDistinctDiscMetadata() {
        var first = row("/1", artist: "John Williams", albumArtist: nil,
                        album: "Hook: The Ultimate Edition - Score Presentation", title: "First", track: 1)
        var second = row("/2", artist: "John Williams", albumArtist: nil,
                         album: "Hook: The Ultimate Edition - Additional Music", title: "Second", track: 1)
        second.discNo = 2
        let albums = LibraryGrouping.albums(from: [second, first])
        XCTAssertEqual(albums.count, 1)
        XCTAssertEqual(albums[0].title, "Hook: The Ultimate Edition")
        XCTAssertEqual(albums[0].discs.map(\.number), [1, 2])
        first.discNo = 2
        XCTAssertEqual(LibraryGrouping.albums(from: [first, second]).count, 2)
    }

    func testRemoteAlbumArtworkFallsBackToTrackThatHasPrimaryImage() {
        let sourceID = UUID()
        func remoteRow(_ itemID: String, track: Int, primaryImageTag: String?) -> LibraryRow {
            var value = row("jellyfin://\(sourceID.uuidString)/\(itemID)", artist: "Daft Punk",
                            albumArtist: "Daft Punk", album: "Alive 2007",
                            title: "Track \(track)", track: track)
            value.remoteReference = .jellyfin(sourceID: sourceID, itemID: itemID)
            value.primaryImageTag = primaryImageTag
            return value
        }

        let albums = LibraryGrouping.albums(from: [
            remoteRow("no-cover", track: 1, primaryImageTag: nil),
            remoteRow("has-cover", track: 2, primaryImageTag: "cover-tag")
        ])

        XCTAssertEqual(albums.first?.artworkRow?.remoteReference,
                       .jellyfin(sourceID: sourceID, itemID: "has-cover"))
        XCTAssertEqual(albums.first?.artworkRow?.primaryImageTag, "cover-tag")
    }
}
