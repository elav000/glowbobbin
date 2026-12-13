import Foundation

/// A queue reference. A Jellyfin item keeps its identity when the server URL
/// or the item's library membership changes.
enum TrackReference: Equatable, Hashable {
    case file(URL)
    case jellyfin(sourceID: UUID, itemID: String)

    var fileURL: URL? {
        if case .file(let url) = self { return url }
        return nil
    }

    var playlistEntry: String {
        switch self {
        case .file(let url): return url.isFileURL ? url.path : url.absoluteString
        case .jellyfin(let sourceID, let itemID):
            var parts = URLComponents()
            parts.scheme = "glowbobbin-jellyfin"
            parts.host = sourceID.uuidString.lowercased()
            parts.path = "/\(itemID)"
            return parts.url!.absoluteString
        }
    }

    init?(playlistEntry: String) {
        guard let parts = URLComponents(string: playlistEntry),
              parts.scheme == "glowbobbin-jellyfin",
              let host = parts.host, let sourceID = UUID(uuidString: host),
              parts.path.count > 1, parts.query == nil, parts.fragment == nil else { return nil }
        self = .jellyfin(sourceID: sourceID, itemID: String(parts.path.dropFirst()))
    }
}

/// A single playable item in the playlist.
final class Track {
    let reference: TrackReference
    var url: URL? { reference.fileURL }
    /// Title supplied explicitly (e.g. from an .m3u/.pls `#EXTINF`).
    var explicitTitle: String?
    /// Embedded-tag metadata, filled in asynchronously.
    var taggedArtist: String?
    var taggedTitle: String?
    var duration: TimeInterval?   // seconds, filled in lazily when known
    private(set) var metadataLoaded = false

    init(url: URL, title: String? = nil, duration: TimeInterval? = nil) {
        self.reference = .file(url)
        self.explicitTitle = title
        self.duration = duration
    }

    init(reference: TrackReference, title: String? = nil, duration: TimeInterval? = nil) {
        self.reference = reference
        self.explicitTitle = title
        self.duration = duration
    }

    static func defaultTitle(for url: URL) -> String {
        url.deletingPathExtension().lastPathComponent
    }

    /// Preference order: explicit (playlist) title, then `Artist - Title` from
    /// tags, then just the tagged title, then the filename — mirroring how
    /// Winamp/Webamp display entries.
    var displayTitle: String {
        if let explicit = explicitTitle, !explicit.isEmpty { return explicit }
        if let artist = taggedArtist, !artist.isEmpty,
           let title = taggedTitle, !title.isEmpty {
            return "\(artist) - \(title)"
        }
        if let title = taggedTitle, !title.isEmpty { return title }
        if let url { return Track.defaultTitle(for: url) }
        if case .jellyfin(_, let itemID) = reference { return itemID }
        return "Unknown track"
    }

    func applyMetadata(artist: String?, title: String?, duration: TimeInterval?) {
        taggedArtist = artist?.trimmingCharacters(in: .whitespacesAndNewlines)
        taggedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let duration, duration > 0 { self.duration = duration }
        metadataLoaded = true
    }
}

extension Track {
    /// Audio file extensions we attempt to play.
    static let supportedExtensions: Set<String> = [
        "mp3", "m4a", "aac", "wav", "aif", "aiff", "flac", "ogg", "opus", "alac", "caf"
    ]

    static func isSupportedAudio(_ url: URL) -> Bool {
        supportedExtensions.contains(url.pathExtension.lowercased())
    }
}
