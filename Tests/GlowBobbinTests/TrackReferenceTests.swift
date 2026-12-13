import XCTest
@testable import GlowBobbin

final class TrackReferenceTests: XCTestCase {
    func testJellyfinReferenceSurvivesPlaylistExportAndImport() throws {
        let sourceID = UUID()
        let reference = TrackReference.jellyfin(sourceID: sourceID, itemID: "deadcafe1234")
        let track = Track(reference: reference, title: "Artist - Song", duration: 123)
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("m3u8")
        defer { try? FileManager.default.removeItem(at: file) }

        try PlaylistWriter.write([track], to: file)
        let imported = PlaylistImporter.tracks(from: file)
        XCTAssertEqual(imported.count, 1)
        XCTAssertEqual(imported.first?.reference, reference)
        XCTAssertEqual(imported.first?.displayTitle, "Artist - Song")
        XCTAssertNil(imported.first?.url)
    }

    func testRemovingMissingFilesRetainsJellyfinItems() {
        let playlist = Playlist()
        let remote = Track(reference: .jellyfin(sourceID: UUID(), itemID: "item"), title: "Remote")
        let missing = Track(url: URL(fileURLWithPath: "/no-such-file-\(UUID().uuidString).mp3"))
        playlist.append([missing, remote])

        playlist.removeMissingFiles()
        XCTAssertEqual(playlist.tracks.count, 1)
        XCTAssertTrue(playlist.tracks[0] === remote)
    }
}
