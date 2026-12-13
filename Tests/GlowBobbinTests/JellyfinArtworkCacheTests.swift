import XCTest
@testable import GlowBobbin

final class JellyfinArtworkCacheTests: XCTestCase {
    private var suite: UserDefaults!
    private var suiteName: String!
    private var directory: URL!

    override func setUp() {
        super.setUp()
        suiteName = "JellyfinArtworkCacheTests-\(UUID().uuidString)"
        suite = UserDefaults(suiteName: suiteName)
        JellyfinArtworkCache.defaults = suite
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("glowbobbin-artwork-cache-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        suite.removePersistentDomain(forName: suiteName)
        JellyfinArtworkCache.defaults = .standard
        super.tearDown()
    }

    func testCacheIsEnabledByDefaultAndRoundTripsByImageIdentity() {
        let cache = JellyfinArtworkCache(directory: directory)
        let sourceID = UUID()
        let first = Data([1, 2, 3])
        cache.store(first, sourceID: sourceID, itemID: "album1", imageTag: "v1", width: 400)

        XCTAssertTrue(JellyfinArtworkCache.isEnabled)
        XCTAssertEqual(cache.data(sourceID: sourceID, itemID: "album1",
                                  imageTag: "v1", width: 400), first)
        XCTAssertNil(cache.data(sourceID: sourceID, itemID: "album1",
                                imageTag: "v2", width: 400))
        XCTAssertNil(cache.data(sourceID: sourceID, itemID: "album1",
                                imageTag: "v1", width: 200))
        XCTAssertEqual(cache.sizeInBytes(), Int64(first.count))
    }

    func testDisabledCacheDoesNotReadOrWritePersistentArtwork() {
        let cache = JellyfinArtworkCache(directory: directory)
        let sourceID = UUID()
        cache.store(Data([1]), sourceID: sourceID, itemID: "album1",
                    imageTag: "v1", width: 400)
        JellyfinArtworkCache.isEnabled = false

        XCTAssertNil(cache.data(sourceID: sourceID, itemID: "album1",
                                imageTag: "v1", width: 400))
        cache.store(Data([2, 3]), sourceID: sourceID, itemID: "album2",
                    imageTag: "v1", width: 400)
        XCTAssertEqual(cache.sizeInBytes(), 1)
    }

    func testClearAndSourceDeletionRemoveTheExpectedFiles() {
        let cache = JellyfinArtworkCache(directory: directory)
        let firstSource = UUID()
        let secondSource = UUID()
        cache.store(Data([1]), sourceID: firstSource, itemID: "album1",
                    imageTag: "v1", width: 400)
        cache.store(Data([2, 3]), sourceID: secondSource, itemID: "album2",
                    imageTag: "v1", width: 400)

        cache.delete(sourceID: firstSource)
        XCTAssertEqual(cache.sizeInBytes(), 2)
        cache.clear()
        XCTAssertEqual(cache.sizeInBytes(), 0)
    }
}
