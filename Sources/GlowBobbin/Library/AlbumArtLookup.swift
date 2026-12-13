import CryptoKit
import Foundation

/// Looks up cover art for albums that have neither embedded artwork nor a cover
/// file on disk.
///
/// Primary source is **MusicBrainz + the Cover Art Archive**: free, no API key,
/// no registration, CC-licensed images. It's a two-step lookup — search
/// MusicBrainz for a release MBID, then ask the archive for that release's
/// front cover. The **iTunes Search API** is a keyless fallback with a better
/// hit rate on mainstream releases.
///
/// This is **opt-in**: it sends artist/album names to a third party, which a
/// local player must not do silently.
enum AlbumArtSource: String, Codable {
    case coverArtArchive, itunes
}

/// Pure request/response handling, split out so it can be tested without
/// touching the network.
enum AlbumArtLookup {
    /// MusicBrainz asks that clients identify themselves with contact info;
    /// requests with a generic User-Agent may be blocked.
    static let userAgent = "GlowBobbin/0.1.0 ( https://github.com/elav000/glowbobbin )"

    /// MusicBrainz is strict about request rate — one per second, with backoff
    /// on 429/503.
    static let minRequestInterval: TimeInterval = 1.0

    static func musicBrainzURL(artist: String, album: String) -> URL? {
        let query = "artist:\"\(escape(artist))\" AND release:\"\(escape(album))\""
        var components = URLComponents(string: "https://musicbrainz.org/ws/2/release")
        components?.queryItems = [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "fmt", value: "json"),
            URLQueryItem(name: "limit", value: "1")
        ]
        return components?.url
    }

    /// Lucene special characters would otherwise break the query.
    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "")
            .replacingOccurrences(of: "\"", with: "")
            .replacingOccurrences(of: ":", with: " ")
    }

    static func coverArtURL(mbid: String, size: Int = 500) -> URL? {
        URL(string: "https://coverartarchive.org/release/\(mbid)/front-\(size)")
    }

    static func itunesURL(artist: String, album: String) -> URL? {
        var components = URLComponents(string: "https://itunes.apple.com/search")
        components?.queryItems = [
            URLQueryItem(name: "term", value: "\(artist) \(album)"),
            URLQueryItem(name: "entity", value: "album"),
            URLQueryItem(name: "limit", value: "1")
        ]
        return components?.url
    }

    /// First release MBID in a MusicBrainz search response.
    static func firstReleaseID(fromMusicBrainz data: Data) -> String? {
        struct Response: Decodable {
            struct Release: Decodable { let id: String }
            let releases: [Release]
        }
        return (try? JSONDecoder().decode(Response.self, from: data))?.releases.first?.id
    }

    /// iTunes returns a 100px thumbnail URL; the same path serves larger sizes,
    /// so ask for something worth caching.
    static func artworkURL(fromITunes data: Data, size: Int = 600) -> URL? {
        struct Response: Decodable {
            struct Result: Decodable { let artworkUrl100: String? }
            let results: [Result]
        }
        guard let raw = (try? JSONDecoder().decode(Response.self, from: data))?
            .results.first?.artworkUrl100 else { return nil }
        let upscaled = raw.replacingOccurrences(of: "100x100bb", with: "\(size)x\(size)bb")
        return URL(string: upscaled)
    }

    /// Stable cache key for an album, case- and whitespace-insensitive so
    /// "Britney Spears" and "britney spears " share one entry.
    static func cacheKey(artist: String, album: String) -> String {
        let normalized = "\(artist.lowercased().trimmingCharacters(in: .whitespacesAndNewlines))|"
            + album.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let digest = SHA256.hash(data: Data(normalized.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Album names in real libraries carry junk the databases don't have:
    /// "All Eyez on Me Disc 1" finds nothing, "All Eyez on Me" resolves. Returns
    /// the original first, then progressively cleaner variants to try.
    static func albumVariants(_ album: String) -> [String] {
        var variants = [album]
        let patterns = [
            #"[\s\-_]*[\(\[]?\s*(disc|disk|cd|volume|vol)\.?\s*[0-9ivx]+\s*[\)\]]?\s*$"#,
            #"\s*[\(\[][^\)\]]*[\)\]]\s*$"#      // trailing (Deluxe Edition), [Explicit], ...
        ]
        var current = album
        for pattern in patterns {
            let stripped = current.replacingOccurrences(
                of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !stripped.isEmpty, stripped != current {
                variants.append(stripped)
                current = stripped
            }
        }
        var seen = Set<String>()
        return variants.filter { seen.insert($0.lowercased()).inserted }
    }

    /// Both fields are needed for a meaningful search.
    static func isQueryable(artist: String?, album: String?) -> Bool {
        guard let artist = artist?.trimmingCharacters(in: .whitespacesAndNewlines),
              let album = album?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
        return !artist.isEmpty && !album.isEmpty
    }
}
