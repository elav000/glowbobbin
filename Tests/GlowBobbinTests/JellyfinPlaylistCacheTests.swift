import XCTest
@testable import GlowBobbin

final class JellyfinPlaylistCacheTests: XCTestCase {
    func testCachedOrderPreservesDuplicateEntriesAndAccountBoundary() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("glowbobbin-playlist-cache-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = JellyfinPlaylistCache(directory: directory)
        let source = JellyfinSource(serverURL: URL(string: "https://music.example.test")!,
                                    serverID: "server1", userID: "user1")
        let playlist = JellyfinClient.ServerPlaylist(id: "playlist1", name: "e.lav")
        let entries = try JSONDecoder().decode([JellyfinClient.PlaylistEntry].self,
            from: Data("""
            [{"Id":"song1","PlaylistItemId":"entry1","Type":"Audio","Name":"Song"},
             {"Id":"song1","PlaylistItemId":"entry2","Type":"Audio","Name":"Song"}]
            """.utf8))
        await cache.savePlaylists([playlist], source: source, userID: "user1")
        await cache.saveEntries(entries, playlistID: playlist.id,
                                source: source, userID: "user1")
        XCTAssertGreaterThan(JellyfinPlaylistCache.sizeInBytes(directory: directory), 0)

        let loaded = await cache.load(source: source, userID: "user1")
        let snapshot = try XCTUnwrap(loaded)
        XCTAssertEqual(snapshot.playlists.map(\.name), ["e.lav"])
        XCTAssertEqual(snapshot.entriesByPlaylistID[playlist.id]?.map(\.entryID),
                       ["entry1", "entry2"])
        XCTAssertEqual(snapshot.entriesByPlaylistID[playlist.id]?.map(\.item.id),
                       ["song1", "song1"])
        let wrongUser = await cache.load(source: source, userID: "anotherUser")
        XCTAssertNil(wrongUser)
        var otherServer = source
        otherServer.serverID = "server2"
        let wrongServer = await cache.load(source: otherServer, userID: "user1")
        XCTAssertNil(wrongServer)

        await cache.savePlaylists([], source: source, userID: "user1")
        let prunedValue = await cache.load(source: source, userID: "user1")
        let pruned = try XCTUnwrap(prunedValue)
        XCTAssertTrue(pruned.entriesByPlaylistID.isEmpty)
        JellyfinPlaylistCache.delete(sourceID: source.id, directory: directory)
        let deleted = await cache.load(source: source, userID: "user1")
        XCTAssertNil(deleted)
        await cache.savePlaylists([playlist], source: source, userID: "user1")
        JellyfinPlaylistCache.clear(directory: directory)
        XCTAssertEqual(JellyfinPlaylistCache.sizeInBytes(directory: directory), 0)
        let cleared = await cache.load(source: source, userID: "user1")
        XCTAssertNil(cleared)
    }
}
