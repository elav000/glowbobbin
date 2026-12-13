import XCTest
@testable import GlowBobbin

final class MusicShortcutTests: XCTestCase {
    func testDestinationComparisonIgnoresBookmarkIdentityButDetectsNavigationChanges() {
        let saved = MusicShortcut(name: "Albums", remote: true, sourceID: UUID(), category: 2, libraryID: "collection")
        var current = saved
        current.id = UUID()
        current.name = "Renamed"
        current.playlistID = "previous-playlist"
        XCTAssertTrue(saved.hasSameDestination(as: current))
        current.libraryID = "different-collection"
        XCTAssertFalse(saved.hasSameDestination(as: current))
        current = saved
        current.query = "BT"
        XCTAssertFalse(saved.hasSameDestination(as: current))
        current = saved
        current.album = "An Album"
        XCTAssertFalse(saved.hasSameDestination(as: current))
        current = saved
        current.ascending.toggle()
        XCTAssertFalse(saved.hasSameDestination(as: current))
    }

    func testLocalViewRestoresQueryFilterAndSortWithoutPlayback() throws {
        let path = NSTemporaryDirectory() + "shortcut-local-\(UUID().uuidString).sqlite"
        defer {
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
        }
        let database = try XCTUnwrap(LibraryDatabase(path: path))
        var playbackActions = 0
        let browser = LibraryBrowserWindowController(database: database,
            scanner: LibraryScanner(database: database), colors: .classic,
            onAdd: { _, _ in playbackActions += 1 }, onPlayNext: { _ in playbackActions += 1 },
            onManageFolders: {})
        var shortcut = MusicShortcut(name: "Local Albums", remote: false, category: 2)
        shortcut.localOnly = true
        shortcut.query = "BT"
        shortcut.sort = "year"
        shortcut.ascending = false
        browser.restoreShortcut(shortcut)
        let captured = browser.captureShortcut()
        XCTAssertEqual(captured.category, 2)
        XCTAssertTrue(captured.localOnly)
        XCTAssertEqual(captured.query, "BT")
        XCTAssertEqual(captured.sort, "year")
        XCTAssertFalse(captured.ascending)
        XCTAssertEqual(playbackActions, 0)
        browser.window?.orderOut(nil)
    }

    func testSavedViewsRoundTripAndPreserveOrderWithIsolatedDefaults() throws {
        let suite = "MusicShortcutTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = MusicShortcutStore(defaults: defaults)
        XCTAssertTrue(store.load().isEmpty)
        var albums = MusicShortcut(name: "Evan’s Albums", remote: true,
            sourceID: UUID(), category: 2, libraryID: "collection-id", query: "BT")
        albums.sort = "year"
        albums.ascending = false
        albums.album = "Movement in Still Life"
        albums.albumArtist = "BT"
        var folders = MusicShortcut(name: "Soundtracks", remote: true,
            sourceID: albums.sourceID, category: 4)
        folders.folders = [.init(id: "folder-id", name: "Soundtracks")]
        try store.save([albums, folders])
        XCTAssertEqual(store.load(), [albums, folders])
        albums.name = "BT Albums"
        try store.save([folders, albums])
        XCTAssertEqual(store.load().map(\.id), [folders.id, albums.id])
        XCTAssertEqual(store.load().last?.libraryID, "collection-id")
        XCTAssertEqual(store.load().last?.name, "BT Albums")
        try store.save([albums])
        XCTAssertEqual(store.load(), [albums])
    }
}
