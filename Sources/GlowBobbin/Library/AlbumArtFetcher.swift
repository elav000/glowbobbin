import Foundation

/// Fetches cover art from the Cover Art Archive, falling back to iTunes.
///
/// Opt-in — see `LibrarySettingsStore.fetchArtworkOnline`. Runs off the main
/// thread at low priority; nothing here should ever compete with playback.
final class AlbumArtFetcher {
    typealias Transport = (URL, [String: String]) async -> Data?

    private let cache: AlbumArtCache
    private let transport: Transport
    private let minInterval: TimeInterval
    /// Only ever touched inside `throttle()`, which is serialized by the actor
    /// the fetcher is driven from; a lock here would be unavailable in an async
    /// context anyway.
    private var lastRequest: Date?

    init(cache: AlbumArtCache = AlbumArtCache(),
         minInterval: TimeInterval = AlbumArtLookup.minRequestInterval,
         transport: @escaping Transport = AlbumArtFetcher.liveTransport) {
        self.cache = cache
        self.minInterval = minInterval
        self.transport = transport
    }

    /// Cover art for an album, or nil. Cached results (including misses) short
    /// circuit before any network call.
    /// `ignoringCachedMiss` is set when the user explicitly asks for a refetch:
    /// they may have just fixed the tags, so a remembered miss must not
    /// silently block them.
    func artwork(artist: String, album: String,
                 ignoringCachedMiss: Bool = false) async -> Data? {
        guard AlbumArtLookup.isQueryable(artist: artist, album: album) else { return nil }
        let key = AlbumArtLookup.cacheKey(artist: artist, album: album)
        if let cached = cache.cachedImageData(for: key) {
            AppLog.write("art", "cache hit for \(artist) - \(album)")
            return cached
        }
        if !ignoringCachedMiss, cache.hasFreshMiss(for: key) {
            AppLog.write("art", "cached miss for \(artist) - \(album), skipping")
            return nil
        }

        // Real-world album tags carry "Disc 1", "(Deluxe Edition)" and the like,
        // which the databases don't have; try progressively cleaner variants.
        for variant in AlbumArtLookup.albumVariants(album) {
            if let data = await fetchFromCoverArtArchive(artist: artist, album: variant) {
                AppLog.write("art", "found via Cover Art Archive: \(artist) - \(variant)")
                cache.store(data, for: key)
                return data
            }
            if let data = await fetchFromITunes(artist: artist, album: variant) {
                AppLog.write("art", "found via iTunes: \(artist) - \(variant)")
                cache.store(data, for: key)
                return data
            }
        }
        AppLog.write("art", "no art found for \(artist) - \(album)")
        cache.recordMiss(for: key)
        return nil
    }

    /// Art fetched earlier, straight from disk. No opt-in needed — the file
    /// only exists because a fetch was already authorized.
    func cachedArtwork(artist: String, album: String) -> Data? {
        guard AlbumArtLookup.isQueryable(artist: artist, album: album) else { return nil }
        return cache.cachedImageData(for: AlbumArtLookup.cacheKey(artist: artist, album: album))
    }

    private func fetchFromCoverArtArchive(artist: String, album: String) async -> Data? {
        guard let searchURL = AlbumArtLookup.musicBrainzURL(artist: artist, album: album) else {
            return nil
        }
        await throttle()
        guard let searchData = await transport(searchURL, headers) else {
            AppLog.write("art", "musicbrainz request failed for \(artist) - \(album)")
            return nil
        }
        guard let mbid = AlbumArtLookup.firstReleaseID(fromMusicBrainz: searchData) else {
            AppLog.write("art", "musicbrainz had no release for \(artist) - \(album)")
            return nil
        }
        guard let artURL = AlbumArtLookup.coverArtURL(mbid: mbid) else { return nil }
        await throttle()
        let art = await transport(artURL, headers)
        if art == nil { AppLog.write("art", "cover art archive had nothing for release \(mbid)") }
        return art
    }

    private func fetchFromITunes(artist: String, album: String) async -> Data? {
        guard let searchURL = AlbumArtLookup.itunesURL(artist: artist, album: album) else {
            return nil
        }
        await throttle()
        guard let data = await transport(searchURL, headers),
              let artURL = AlbumArtLookup.artworkURL(fromITunes: data) else { return nil }
        return await transport(artURL, headers)
    }

    private var headers: [String: String] {
        ["User-Agent": AlbumArtLookup.userAgent]
    }

    /// Keeps requests at or under one per `minInterval`, as MusicBrainz asks.
    private func throttle() async {
        let previous = lastRequest
        lastRequest = Date()
        guard let previous else { return }
        let elapsed = Date().timeIntervalSince(previous)
        if elapsed < minInterval {
            try? await Task.sleep(nanoseconds: UInt64((minInterval - elapsed) * 1_000_000_000))
        }
    }

    static let liveTransport: Transport = { url, headers in
        var request = URLRequest(url: url)
        for (field, value) in headers { request.setValue(value, forHTTPHeaderField: field) }
        request.timeoutInterval = 15
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { return nil }
        return data
    }
}
