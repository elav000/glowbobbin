import Foundation

/// `SearchProvider` over the local SQLite index. Songs only. Adding a result
/// (`tracks(for:)`) lazily reads embedded tags and writes them back into the
/// index — the only place enrichment happens (opt-in/passive Library).
final class LibraryProvider: SearchProvider {
    private let database: LibraryDatabase
    private let tagReader: TagReader
    private let searchLimit = 200

    init(database: LibraryDatabase, tagReader: @escaping TagReader = AudioTagReader.live) {
        self.database = database
        self.tagReader = tagReader
    }

    let id: ProviderID = .library
    let displayName = "Library"
    let isAvailable = true
    func supportedKinds() -> Set<SearchKind> { [.song] }

    func search(_ query: String, kinds: Set<SearchKind>) async -> [SearchResult] {
        guard kinds.contains(.song) else { return [] }
        return database.search(query, limit: searchLimit).map { row in
            SearchResult(
                id: "library:\(row.path)",
                provider: .library,
                kind: .song,
                title: displayTitle(for: row),
                subtitle: row.artist,
                duration: row.duration,
                ref: ProviderItemRef(provider: .library, handle: row.path))
        }
    }

    func tracks(for ref: ProviderItemRef) async -> [Track] {
        let url = URL(fileURLWithPath: ref.handle)
        let track = Track(url: url)
        let tags = await tagReader(url)
        database.applyTags(path: ref.handle, artist: tags.artist, title: tags.title,
                           album: tags.album, duration: tags.duration)
        track.applyMetadata(artist: tags.artist, title: tags.title, duration: tags.duration)
        return [track]
    }

    private func displayTitle(for row: LibraryRow) -> String {
        if let artist = row.artist, !artist.isEmpty, let title = row.title, !title.isEmpty {
            return "\(artist) - \(title)"
        }
        if let title = row.title, !title.isEmpty { return title }
        return row.filename
    }
}
