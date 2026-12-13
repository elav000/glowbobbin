import Foundation

/// Display groupings over the existing SQLite read model. These are rebuilt
/// from visible tracks; the source/item reference on each row remains intact.
struct LibraryAlbumGroup {
    let title: String
    let artist: String
    let year: Int?
    let genre: String?
    let tracks: [LibraryRow]

    var discs: [(number: Int, tracks: [LibraryRow])] {
        Dictionary(grouping: tracks) { LibraryGrouping.discNumber(for: $0) }
            .map { (number: $0.key, tracks: $0.value) }
            .sorted { $0.number < $1.number }
    }

    var artworkRow: LibraryRow? {
        tracks.first { $0.albumItemID != nil && $0.albumImageTag != nil }
            ?? tracks.first { $0.remoteReference != nil && $0.primaryImageTag != nil }
            ?? tracks.first { $0.remoteReference == nil }
            ?? tracks.first
    }

    var duration: TimeInterval {
        tracks.reduce(0) { $0 + ($1.duration ?? 0) }
    }
}

struct LibraryArtistGroup {
    let name: String
    let albums: [LibraryAlbumGroup]

    var tracks: [LibraryRow] { albums.flatMap(\.tracks) }
    var artworkRow: LibraryRow? { albums.compactMap(\.artworkRow).first }
}

/// Prepared away from AppKit's main thread for a Library gallery reload.
struct LibraryGallerySnapshot {
    let albums: [LibraryAlbumGroup]
    let artists: [LibraryArtistGroup]

    init(rows: [LibraryRow], query: String) {
        let allAlbums = LibraryGrouping.albums(from: rows)
        albums = LibraryGrouping.filteredAlbums(allAlbums, query: query)
        artists = LibraryGrouping.filteredArtists(LibraryGrouping.artists(from: allAlbums), query: query)
    }
}

enum LibraryGrouping {
    private struct AlbumKey: Hashable {
        let title: String
        let artist: String
    }

    static func albums(from rows: [LibraryRow]) -> [LibraryAlbumGroup] {
        // Some servers tag each disc with a descriptive subtitle. Merge only
        // when each subtitle identifies a distinct, explicitly numbered disc.
        let candidates = Dictionary(grouping: rows) { row in
            AlbumKey(title: albumTitle(row.album).components(separatedBy: " - ").first ?? "Unknown Album",
                     artist: clean(row.albumArtist ?? row.artist, fallback: "Unknown Artist"))
        }
        let multiDiscTitles = Set(candidates.compactMap { key, tracks -> AlbumKey? in
            let titles = Dictionary(grouping: tracks) { albumTitle($0.album) }
            guard titles.count > 1 else { return nil }
            var discs = Set<Int>()
            for (title, rows) in titles {
                guard title.hasPrefix(key.title + " - "),
                      rows.allSatisfy({ ($0.discNo ?? 0) > 0 }) else { return nil }
                let numbers = Set(rows.compactMap(\.discNo))
                guard numbers.count == 1, let number = numbers.first,
                      discs.insert(number).inserted else { return nil }
            }
            return key
        })
        let groups = Dictionary(grouping: rows) { row in
            let title = albumTitle(row.album)
            let artist = clean(row.albumArtist ?? row.artist, fallback: "Unknown Artist")
            let base = AlbumKey(title: title.components(separatedBy: " - ").first ?? title, artist: artist)
            return multiDiscTitles.contains(base) ? base : AlbumKey(title: title, artist: artist)
        }
        return groups.map { key, tracks in
            let ordered = tracks.sorted {
                let left = (discNumber(for: $0), $0.trackNo ?? 0, $0.title ?? $0.filename)
                let right = (discNumber(for: $1), $1.trackNo ?? 0, $1.title ?? $1.filename)
                return left < right
            }
            return LibraryAlbumGroup(title: key.title, artist: key.artist,
                                     year: tracks.compactMap(\.year).first,
                                     genre: tracks.compactMap(\.genre).first,
                                     tracks: ordered)
        }.sorted {
            let titleOrder = $0.title.localizedStandardCompare($1.title)
            if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
            return $0.artist.localizedStandardCompare($1.artist) == .orderedAscending
        }
    }

    static func artists(from albums: [LibraryAlbumGroup]) -> [LibraryArtistGroup] {
        Dictionary(grouping: albums, by: \.artist).map { name, albums in
            LibraryArtistGroup(name: name, albums: albums.sorted {
                if $0.year != $1.year { return ($0.year ?? 0) > ($1.year ?? 0) }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            })
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func filteredAlbums(_ albums: [LibraryAlbumGroup], query: String) -> [LibraryAlbumGroup] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return albums }
        return albums.filter {
            $0.title.localizedStandardContains(needle) || $0.artist.localizedStandardContains(needle)
        }
    }

    static func filteredArtists(_ artists: [LibraryArtistGroup], query: String) -> [LibraryArtistGroup] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return artists }
        return artists.filter { $0.name.localizedStandardContains(needle) }
    }

    // Strip only an explicit trailing disc label; edition subtitles stay intact.
    private static let discSuffix = try! NSRegularExpression(
        pattern: #"(?i)\s*[-–—:]?\s*[\[(]?\s*(?:disc|disk|cd)\s*([0-9]+)(?:\s*(?:of|/)\s*[0-9]+)?\s*[\])]?$"#)

    private static func discLabel(_ title: String) -> NSTextCheckingResult? {
        discSuffix.firstMatch(in: title, range: NSRange(title.startIndex..., in: title))
    }

    static func albumTitle(_ title: String?) -> String {
        let title = clean(title, fallback: "Unknown Album")
        guard let match = discLabel(title), let range = Range(match.range, in: title) else { return title }
        let base = String(title[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        return base.isEmpty ? title : base
    }

    static func discNumber(for row: LibraryRow) -> Int {
        if let number = row.discNo, number > 0 { return number }
        if let title = row.album, let match = discLabel(title),
           let range = Range(match.range(at: 1), in: title),
           let number = Int(title[range]), number > 0 { return number }
        return 1
    }

    private static func clean(_ value: String?, fallback: String) -> String {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? fallback : trimmed
    }
}
