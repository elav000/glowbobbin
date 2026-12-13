import XCTest
@testable import GlowBobbin

final class LibraryPerformanceProbeTests: XCTestCase {
    func testProbe() async throws {
        guard let path = ProcessInfo.processInfo.environment["GLOWBOBBIN_LIBRARY_BENCH_DB"] else {
            throw XCTSkip("Set GLOWBOBBIN_LIBRARY_BENCH_DB to a temporary SQLite backup")
        }
        let db = try XCTUnwrap(LibraryDatabase(path: path))
        let loader = LibraryBrowseLoader(database: db)
        let loadStart = CFAbsoluteTimeGetCurrent()
        let loaded = await loader.load(LibraryBrowseRequest(sort: .title, ascending: true,
            filter: nil, source: .all, galleryQuery: "", viewMode: .artists))
        print("LIBRARY_BENCH background rows=\(loaded?.rows.count ?? 0) albums=\(loaded?.gallery?.albums.count ?? 0) elapsed=\(String(format: "%.3f", CFAbsoluteTimeGetCurrent() - loadStart))s")
        XCTAssertNotNil(loaded)
        let rows = db.browse(sort: .title, ascending: true, filter: nil, limit: 0)
        let groupsStart = CFAbsoluteTimeGetCurrent()
        let albums = LibraryGrouping.albums(from: rows)
        let artists = LibraryGrouping.artists(from: albums)
        print("LIBRARY_BENCH grouping albums=\(albums.count) artists=\(artists.count) elapsed=\(String(format: "%.3f", CFAbsoluteTimeGetCurrent() - groupsStart))s")
        for column: SortColumn in [.title, .artist, .bpm] {
            let start = CFAbsoluteTimeGetCurrent()
            let rows = db.browse(sort: column, ascending: true, filter: nil, limit: 0)
            let elapsed = CFAbsoluteTimeGetCurrent() - start
            print("LIBRARY_BENCH column=\(column) rows=\(rows.count) elapsed=\(String(format: "%.3f", elapsed))s")
        }
    }
}
