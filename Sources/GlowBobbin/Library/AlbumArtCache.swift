import Foundation

/// On-disk cache for fetched cover art.
///
/// Misses are cached too, with a timestamp — without that, every album the
/// services don't know about is re-queried on every launch, which is both slow
/// and rude to a free service.
final class AlbumArtCache {
    private let directory: URL
    private let missRetryInterval: TimeInterval

    /// `missRetryInterval` defaults to a week: long enough to stop hammering,
    /// short enough that newly-added releases are eventually picked up.
    init(directory: URL? = nil, missRetryInterval: TimeInterval = 7 * 24 * 60 * 60) {
        self.directory = directory ?? AlbumArtCache.defaultDirectory()
        self.missRetryInterval = missRetryInterval
        try? FileManager.default.createDirectory(at: self.directory,
                                                 withIntermediateDirectories: true)
    }

    private static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask)[0]
        return base.appendingPathComponent("GlowBobbin/ArtworkCache", isDirectory: true)
    }

    private func imageURL(_ key: String) -> URL {
        directory.appendingPathComponent("\(key).img")
    }

    private func missURL(_ key: String) -> URL {
        directory.appendingPathComponent("\(key).miss")
    }

    func cachedImageData(for key: String) -> Data? {
        try? Data(contentsOf: imageURL(key))
    }

    func store(_ data: Data, for key: String) {
        try? data.write(to: imageURL(key), options: .atomic)
        try? FileManager.default.removeItem(at: missURL(key))
    }

    func recordMiss(for key: String, now: Date = Date()) {
        let stamp = String(now.timeIntervalSince1970)
        try? Data(stamp.utf8).write(to: missURL(key), options: .atomic)
    }

    /// True while a recorded miss is still fresh, meaning don't re-query yet.
    func hasFreshMiss(for key: String, now: Date = Date()) -> Bool {
        guard let raw = try? Data(contentsOf: missURL(key)),
              let text = String(data: raw, encoding: .utf8),
              let seconds = TimeInterval(text) else { return false }
        return now.timeIntervalSince1970 - seconds < missRetryInterval
    }

    /// Skip the network entirely when we already know the answer.
    func shouldSkipLookup(for key: String, now: Date = Date()) -> Bool {
        cachedImageData(for: key) != nil || hasFreshMiss(for: key, now: now)
    }

    func clear() {
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
}
