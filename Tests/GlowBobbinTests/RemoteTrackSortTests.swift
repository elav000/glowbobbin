import XCTest
@testable import GlowBobbin

final class RemoteTrackSortTests: XCTestCase {
    private func row(_ id: String, title: String, artist: String? = nil,
                     album: String? = nil, albumID: String? = nil,
                     trackNo: Int? = nil, bitrate: Int? = nil) -> LibraryRow {
        LibraryRow(path: "glowbobbin-jellyfin://server/\(id)", root: "server",
            filename: title, artist: artist, albumArtist: artist, album: album,
            title: title, trackNo: trackNo, discNo: 1, year: nil, genre: nil,
            duration: nil, size: 0, mtime: 0, tagsRead: 1,
            bitrate: bitrate, sampleRate: nil, channels: nil, bitDepth: nil,
            codec: nil, bpm: nil, key: nil, albumItemID: albumID)
    }

    func testNumericSortKeepsMissingMetadataLastInBothDirections() {
        let low = row("low", title: "Low", bitrate: 128)
        let high = row("high", title: "High", bitrate: 320)
        let missing = row("missing", title: "Missing")
        let rows = [missing, high, low]
        XCTAssertEqual(rows.sorted { RemoteTrackSort.precedes($0, $1,
            columnID: "bitrate", ascending: true) }.map(\.filename),
            ["Low", "High", "Missing"])
        XCTAssertEqual(rows.sorted { RemoteTrackSort.precedes($0, $1,
            columnID: "bitrate", ascending: false) }.map(\.filename),
            ["High", "Low", "Missing"])
    }

    func testAlbumActionsUseJellyfinAlbumIdentityAndTrackOrder() {
        let second = row("second", title: "Second", artist: "A",
                         album: "Hits", albumID: "album-a", trackNo: 2)
        let first = row("first", title: "First", artist: "A",
                        album: "Hits", albumID: "album-a", trackNo: 1)
        let otherEdition = row("other", title: "Other", artist: "A",
                               album: "Hits", albumID: "album-b", trackNo: 1)
        XCTAssertEqual(RemoteTrackSort.albumRows(for: second,
            in: [second, otherEdition, first]).map(\.filename), ["First", "Second"])
        XCTAssertEqual(RemoteTrackSort.artistRows(for: first,
            in: [second, otherEdition, first]).count, 3)
        let untitled = row("untitled", title: "Untitled", artist: "A", albumID: "album-c")
        XCTAssertEqual(RemoteTrackSort.albumRows(for: untitled,
            in: [untitled, first]).map(\.filename), ["Untitled"])
    }
}
