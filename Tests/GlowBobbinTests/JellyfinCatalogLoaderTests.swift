import XCTest
@testable import GlowBobbin

final class JellyfinCatalogLoaderTests: XCTestCase {
    private func item(_ id: String, libraryID: String) throws -> JellyfinClient.CatalogItem {
        var item = try JSONDecoder().decode(JellyfinClient.CatalogItem.self,
            from: Data("{\"Id\":\"\(id)\",\"Name\":\"\(id)\",\"Type\":\"Audio\"}".utf8))
        item.glowBobbinLibraryID = libraryID
        return item
    }

    func testFailedLibraryRetainsSavedRowsWhileOtherLibrariesRefresh() async throws {
        let good = JellyfinClient.MusicLibrary(id: "good", name: "Good", collectionType: "music")
        let bad = JellyfinClient.MusicLibrary(id: "bad", name: "Broken", collectionType: "music")
        let baseline = [try item("old-good", libraryID: good.id),
                        try item("saved-bad", libraryID: bad.id)]

        let outcome = try await JellyfinCatalogLoader.load(
            libraries: [good, bad], baseline: baseline) { library in
                if library.id == bad.id { throw JellyfinError.httpStatus(400) }
                return [try self.item("fresh-good", libraryID: good.id)]
            }

        XCTAssertEqual(outcome.items.map(\.id), ["fresh-good", "saved-bad"])
        XCTAssertEqual(outcome.failures, [bad.id: "HTTP 400"])
        XCTAssertTrue(outcome.missingLibraryIDs.isEmpty)
    }

    func testMissingLibraryDropsItsSavedRows() async throws {
        let good = JellyfinClient.MusicLibrary(id: "good", name: "Good", collectionType: "music")
        let deleted = JellyfinClient.MusicLibrary(id: "deleted", name: "Deleted", collectionType: "music")
        let baseline = [try item("old-good", libraryID: good.id),
                        try item("stale", libraryID: deleted.id)]

        let outcome = try await JellyfinCatalogLoader.load(
            libraries: [good, deleted], baseline: baseline) { library in
                if library.id == deleted.id { throw JellyfinError.httpStatus(404) }
                return [try self.item("fresh-good", libraryID: good.id)]
            }

        XCTAssertEqual(outcome.items.map(\.id), ["fresh-good"])
        XCTAssertTrue(outcome.failures.isEmpty)
        XCTAssertEqual(outcome.missingLibraryIDs, Set([deleted.id]))
    }

    func testFailureMessagesDistinguishAllLibrariesFromSelectedLibrary() {
        let good = JellyfinClient.MusicLibrary(id: "good", name: "Good", collectionType: "music")
        let bad = JellyfinClient.MusicLibrary(id: "bad", name: "Broken", collectionType: "music")
        let failures = [bad.id: "HTTP 400"]

        XCTAssertEqual(JellyfinCatalogLoader.connectionMessage(
            libraries: [good, bad], failures: failures, selectedLibraryID: nil,
            hasVisibleItems: true),
            "1 of 2 music libraries could not be refreshed.")
        XCTAssertEqual(JellyfinCatalogLoader.connectionMessage(
            libraries: [good, bad], failures: failures, selectedLibraryID: bad.id,
            hasVisibleItems: false),
            "Could not load Broken (HTTP 400).")
        XCTAssertEqual(JellyfinCatalogLoader.connectionMessage(
            libraries: [good, bad], failures: failures, selectedLibraryID: bad.id,
            hasVisibleItems: true),
            "Could not refresh Broken (HTTP 400).")
        XCTAssertEqual(JellyfinCatalogLoader.connectionMessage(
            libraries: [good, bad], failures: failures, selectedLibraryID: good.id,
            hasVisibleItems: true), "")
        XCTAssertTrue(JellyfinCatalogLoader.statusSuffix(
            failures: failures, selectedLibraryID: bad.id, hasVisibleItems: true)
            .contains("Showing saved results"))
    }
}
