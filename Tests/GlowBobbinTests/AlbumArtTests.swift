import XCTest
@testable import GlowBobbin

/// Cover Art Archive / iTunes lookup: request building, response parsing and
/// cache-key rules, all exercised without touching the network.
final class AlbumArtLookupTests: XCTestCase {
    func testMusicBrainzURLSearchesArtistAndRelease() {
        let url = AlbumArtLookup.musicBrainzURL(artist: "Britney Spears", album: "Circus")
        let text = url?.absoluteString ?? ""
        XCTAssertTrue(text.hasPrefix("https://musicbrainz.org/ws/2/release"))
        XCTAssertTrue(text.contains("fmt=json"))
        XCTAssertTrue(text.contains("Britney"))
        XCTAssertTrue(text.contains("Circus"))
    }

    /// Quotes and colons would otherwise break the Lucene query.
    func testMusicBrainzURLSurvivesAwkwardTitles() {
        let url = AlbumArtLookup.musicBrainzURL(artist: "AC/DC", album: "Who Made Who: \"Live\"")
        XCTAssertNotNil(url)
    }

    func testCoverArtURLUsesTheFrontImage() {
        let url = AlbumArtLookup.coverArtURL(mbid: "0738e8f3-b98d-4836-873e-5a549bd61751")
        XCTAssertEqual(url?.absoluteString,
                       "https://coverartarchive.org/release/0738e8f3-b98d-4836-873e-5a549bd61751/front-500")
    }

    func testParsesFirstReleaseIDFromMusicBrainz() {
        let json = #"{"releases":[{"id":"abc-123"},{"id":"def-456"}]}"#
        XCTAssertEqual(AlbumArtLookup.firstReleaseID(fromMusicBrainz: Data(json.utf8)), "abc-123")
    }

    func testMusicBrainzParsingHandlesNoResults() {
        XCTAssertNil(AlbumArtLookup.firstReleaseID(fromMusicBrainz: Data(#"{"releases":[]}"#.utf8)))
        XCTAssertNil(AlbumArtLookup.firstReleaseID(fromMusicBrainz: Data("not json".utf8)))
    }

    /// iTunes hands back a 100px URL; the same path serves larger sizes.
    func testITunesArtworkIsUpscaled() {
        let json = #"{"results":[{"artworkUrl100":"https://is1.mzstatic.com/image/thumb/x/100x100bb.jpg"}]}"#
        let url = AlbumArtLookup.artworkURL(fromITunes: Data(json.utf8))
        XCTAssertEqual(url?.absoluteString, "https://is1.mzstatic.com/image/thumb/x/600x600bb.jpg")
    }

    func testITunesParsingHandlesNoResults() {
        XCTAssertNil(AlbumArtLookup.artworkURL(fromITunes: Data(#"{"results":[]}"#.utf8)))
    }

    func testCacheKeyIgnoresCaseAndSurroundingSpace() {
        let a = AlbumArtLookup.cacheKey(artist: "Britney Spears", album: "Circus")
        let b = AlbumArtLookup.cacheKey(artist: " britney spears ", album: "CIRCUS ")
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, AlbumArtLookup.cacheKey(artist: "Britney Spears", album: "Blackout"))
    }

    func testQueryableRequiresBothFields() {
        XCTAssertTrue(AlbumArtLookup.isQueryable(artist: "a", album: "b"))
        XCTAssertFalse(AlbumArtLookup.isQueryable(artist: nil, album: "b"))
        XCTAssertFalse(AlbumArtLookup.isQueryable(artist: "a", album: nil))
        XCTAssertFalse(AlbumArtLookup.isQueryable(artist: "  ", album: "b"))
    }
}

final class AlbumArtCacheTests: XCTestCase {
    private var dir: URL!
    private var cache: AlbumArtCache!

    override func setUp() {
        super.setUp()
        dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("glowbobbin-art-\(UUID().uuidString)")
        cache = AlbumArtCache(directory: dir, missRetryInterval: 60)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: dir)
        super.tearDown()
    }

    func testStoresAndReturnsImageData() {
        cache.store(Data([1, 2, 3]), for: "k")
        XCTAssertEqual(cache.cachedImageData(for: "k"), Data([1, 2, 3]))
    }

    func testUnknownKeyHasNothing() {
        XCTAssertNil(cache.cachedImageData(for: "nope"))
        XCTAssertFalse(cache.shouldSkipLookup(for: "nope"))
    }

    /// Without negative caching, every unknown album is re-queried on every
    /// launch — slow for us and rude to a free service.
    func testFreshMissSuppressesFurtherLookups() {
        cache.recordMiss(for: "k")
        XCTAssertTrue(cache.hasFreshMiss(for: "k"))
        XCTAssertTrue(cache.shouldSkipLookup(for: "k"))
    }

    func testStaleMissAllowsARetry() {
        let now = Date()
        cache.recordMiss(for: "k", now: now.addingTimeInterval(-3600))   // an hour ago
        XCTAssertFalse(cache.hasFreshMiss(for: "k", now: now))
        XCTAssertFalse(cache.shouldSkipLookup(for: "k", now: now))
    }

    func testStoringArtClearsAnEarlierMiss() {
        cache.recordMiss(for: "k")
        cache.store(Data([9]), for: "k")
        XCTAssertFalse(cache.hasFreshMiss(for: "k"))
        XCTAssertEqual(cache.cachedImageData(for: "k"), Data([9]))
    }
}

final class AlbumArtFetcherTests: XCTestCase {
    private func cache() -> AlbumArtCache {
        AlbumArtCache(directory: URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("glowbobbin-fetch-\(UUID().uuidString)"))
    }

    func testFetchesViaCoverArtArchiveFirst() async {
        let art = Data([0xFF, 0xD8])
        let fetcher = AlbumArtFetcher(cache: cache(), minInterval: 0) { url, _ in
            if url.host == "musicbrainz.org" { return Data(#"{"releases":[{"id":"mbid-1"}]}"#.utf8) }
            if url.host == "coverartarchive.org" { return art }
            return nil
        }
        let result = await fetcher.artwork(artist: "Britney Spears", album: "Circus")
        XCTAssertEqual(result, art)
    }

    func testFallsBackToITunesWhenTheArchiveHasNothing() async {
        let art = Data([0x89, 0x50])
        let fetcher = AlbumArtFetcher(cache: cache(), minInterval: 0) { url, _ in
            switch url.host {
            case "musicbrainz.org": return Data(#"{"releases":[]}"#.utf8)
            case "itunes.apple.com":
                return Data(#"{"results":[{"artworkUrl100":"https://x/100x100bb.jpg"}]}"#.utf8)
            case "x": return art
            default: return nil
            }
        }
        let result = await fetcher.artwork(artist: "Britney Spears", album: "Circus")
        XCTAssertEqual(result, art)
    }

    func testSecondLookupIsServedFromCacheWithoutRefetching() async {
        let shared = cache()
        var calls = 0
        let transport: AlbumArtFetcher.Transport = { url, _ in
            calls += 1
            if url.host == "musicbrainz.org" { return Data(#"{"releases":[{"id":"m"}]}"#.utf8) }
            return Data([1])
        }
        let fetcher = AlbumArtFetcher(cache: shared, minInterval: 0, transport: transport)
        _ = await fetcher.artwork(artist: "A", album: "B")
        let callsAfterFirst = calls
        _ = await fetcher.artwork(artist: "A", album: "B")
        XCTAssertEqual(calls, callsAfterFirst, "a cached hit must not hit the network")
    }

    func testAMissIsRememberedSoItIsNotRetried() async {
        let shared = cache()
        var calls = 0
        let fetcher = AlbumArtFetcher(cache: shared, minInterval: 0) { _, _ in
            calls += 1
            return nil
        }
        _ = await fetcher.artwork(artist: "A", album: "B")
        let callsAfterFirst = calls
        _ = await fetcher.artwork(artist: "A", album: "B")
        XCTAssertEqual(calls, callsAfterFirst, "a cached miss must not hit the network")
    }

    func testUntaggedTracksNeverHitTheNetwork() async {
        var calls = 0
        let fetcher = AlbumArtFetcher(cache: cache(), minInterval: 0) { _, _ in
            calls += 1
            return nil
        }
        _ = await fetcher.artwork(artist: "", album: "Circus")
        XCTAssertEqual(calls, 0)
    }
}

final class PlaylistScrollSpeedTests: XCTestCase {
    func testSpeedsIncreaseInOrder() {
        let all = PlaylistScrollSpeed.allCases
        for i in 1..<all.count {
            XCTAssertGreaterThan(all[i].multiplier, all[i - 1].multiplier)
        }
    }

    /// "Slow" is the original one-row-per-line behaviour.
    func testSlowMatchesTheOriginalBehaviour() {
        XCTAssertEqual(PlaylistScrollSpeed.slow.multiplier, 1)
    }

    func testRoundTripsThroughTheStore() {
        let suite = UserDefaults(suiteName: "glowbobbin.scroll.tests")!
        suite.removePersistentDomain(forName: "glowbobbin.scroll.tests")
        PlaylistScrollStore.defaults = suite
        defer { PlaylistScrollStore.defaults = .standard }

        XCTAssertEqual(PlaylistScrollStore.load(), .normal)   // default
        PlaylistScrollStore.save(.faster)
        XCTAssertEqual(PlaylistScrollStore.load(), .faster)
    }
}

/// A tag that exists but is blank must become nil, or `title ?? filename`
/// renders an empty row (real libraries hit this — 17 tracks in a 21k library).
final class BlankTagTests: XCTestCase {
    func testWhitespaceOnlyTagsBecomeNil() {
        XCTAssertNil(AudioTagParse.blank(""))
        XCTAssertNil(AudioTagParse.blank("   "))
        XCTAssertNil(AudioTagParse.blank("\n\t"))
        XCTAssertNil(AudioTagParse.blank(nil))
    }

    func testRealValuesSurviveAndAreTrimmed() {
        XCTAssertEqual(AudioTagParse.blank("Circus"), "Circus")
        XCTAssertEqual(AudioTagParse.blank("  Circus  "), "Circus")
    }

    func testEmptyTagFieldsAreNormalizedAcrossTheStruct() {
        var tags = AudioTags()
        tags.title = ""
        tags.artist = "   "
        tags.album = " Circus "
        tags.genre = ""
        let cleaned = AudioTagParse.blankingEmptyStrings(tags)
        XCTAssertNil(cleaned.title)
        XCTAssertNil(cleaned.artist)
        XCTAssertEqual(cleaned.album, "Circus")
        XCTAssertNil(cleaned.genre)
    }
}

/// Album tags in real libraries carry junk the databases don't have.
final class AlbumVariantTests: XCTestCase {
    func testOriginalIsAlwaysTriedFirst() {
        XCTAssertEqual(AlbumArtLookup.albumVariants("Circus").first, "Circus")
    }

    /// The real failure: MusicBrainz finds nothing for "All Eyez on Me Disc 1"
    /// but resolves "All Eyez on Me".
    func testStripsDiscSuffixes() {
        XCTAssertTrue(AlbumArtLookup.albumVariants("All Eyez on Me Disc 1").contains("All Eyez on Me"))
        XCTAssertTrue(AlbumArtLookup.albumVariants("Greatest Hits CD 2").contains("Greatest Hits"))
        XCTAssertTrue(AlbumArtLookup.albumVariants("Best Of (Disc 2)").contains("Best Of"))
        XCTAssertTrue(AlbumArtLookup.albumVariants("Album [Disk 3]").contains("Album"))
    }

    func testStripsTrailingBracketedEditions() {
        XCTAssertTrue(AlbumArtLookup.albumVariants("Circus (Deluxe Edition)").contains("Circus"))
        XCTAssertTrue(AlbumArtLookup.albumVariants("Thriller [Explicit]").contains("Thriller"))
    }

    func testLeavesCleanNamesAlone() {
        XCTAssertEqual(AlbumArtLookup.albumVariants("Whatever and Ever Amen"),
                       ["Whatever and Ever Amen"])
    }

    /// Stripping must never produce an empty search term.
    func testNeverYieldsAnEmptyVariant() {
        for album in ["Disc 1", "(Deluxe Edition)", "CD 2"] {
            XCTAssertFalse(AlbumArtLookup.albumVariants(album).contains(where: { $0.isEmpty }),
                           "\(album) produced an empty variant")
        }
    }

    func testVariantsAreDeduplicated() {
        let variants = AlbumArtLookup.albumVariants("Circus")
        XCTAssertEqual(Set(variants).count, variants.count)
    }
}

final class AlbumArtVariantFetchTests: XCTestCase {
    /// A disc-suffixed album must still resolve, by retrying the cleaned name.
    func testFallsBackToACleanedAlbumName() async {
        let art = Data([7])
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("glowbobbin-var-\(UUID().uuidString)")
        let fetcher = AlbumArtFetcher(cache: AlbumArtCache(directory: dir), minInterval: 0) { url, _ in
            guard url.host == "musicbrainz.org" else {
                return url.host == "coverartarchive.org" ? art : nil
            }
            // Only the cleaned name resolves, as MusicBrainz really behaves.
            let query = url.query ?? ""
            if query.contains("Disc") { return Data(#"{"releases":[]}"#.utf8) }
            return Data(#"{"releases":[{"id":"mbid"}]}"#.utf8)
        }
        let result = await fetcher.artwork(artist: "2Pac", album: "All Eyez on Me Disc 1")
        XCTAssertEqual(result, art)
    }
}

final class AlbumArtManualRefetchTests: XCTestCase {
    private func cache() -> AlbumArtCache {
        AlbumArtCache(directory: URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("glowbobbin-refetch-\(UUID().uuidString)"))
    }

    /// A remembered miss must not block someone who explicitly asks again —
    /// they may have just corrected the tags.
    func testExplicitRefetchIgnoresACachedMiss() async {
        let shared = cache()
        var attempts = 0
        var art: Data?
        let fetcher = AlbumArtFetcher(cache: shared, minInterval: 0) { url, _ in
            attempts += 1
            guard url.host == "musicbrainz.org" else { return art }
            return art == nil ? Data(#"{"releases":[]}"#.utf8)
                              : Data(#"{"releases":[{"id":"m"}]}"#.utf8)
        }

        _ = await fetcher.artwork(artist: "A", album: "B")          // misses, remembered
        let afterMiss = attempts

        _ = await fetcher.artwork(artist: "A", album: "B")          // automatic: skipped
        XCTAssertEqual(attempts, afterMiss, "a cached miss should suppress automatic lookups")

        art = Data([42])                                            // tags fixed, art now findable
        let found = await fetcher.artwork(artist: "A", album: "B", ignoringCachedMiss: true)
        XCTAssertGreaterThan(attempts, afterMiss, "an explicit refetch must hit the network")
        XCTAssertEqual(found, Data([42]))
    }

    /// A success must clear the miss so the automatic path serves it too.
    func testSuccessfulRefetchClearsTheRememberedMiss() async {
        let shared = cache()
        var art: Data?
        let fetcher = AlbumArtFetcher(cache: shared, minInterval: 0) { url, _ in
            guard url.host == "musicbrainz.org" else { return art }
            return art == nil ? Data(#"{"releases":[]}"#.utf8)
                              : Data(#"{"releases":[{"id":"m"}]}"#.utf8)
        }
        _ = await fetcher.artwork(artist: "A", album: "B")
        art = Data([7])
        _ = await fetcher.artwork(artist: "A", album: "B", ignoringCachedMiss: true)

        let key = AlbumArtLookup.cacheKey(artist: "A", album: "B")
        XCTAssertFalse(shared.hasFreshMiss(for: key))
        let automatic = await fetcher.artwork(artist: "A", album: "B")
        XCTAssertEqual(automatic, Data([7]))
    }
}
