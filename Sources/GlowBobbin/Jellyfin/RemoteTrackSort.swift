import Foundation

/// Sorts the server's cached rows without another Jellyfin request. Missing
/// metadata stays at the end in either direction, as it does in the Library.
enum RemoteTrackSort {
    static func albumRows(for selected: LibraryRow, in catalog: [LibraryRow]) -> [LibraryRow] {
        let albumID = selected.albumItemID.flatMap { $0.isEmpty ? nil : $0 }
        guard albumID != nil || selected.album?.isEmpty == false else { return [] }
        let artist = selected.albumArtist ?? selected.artist
        return catalog.filter { row in
            if let albumID {
                return row.albumItemID == albumID
            }
            return row.album == selected.album && (row.albumArtist ?? row.artist) == artist
        }.sorted(by: albumOrder)
    }

    static func artistRows(for selected: LibraryRow, in catalog: [LibraryRow]) -> [LibraryRow] {
        guard let artist = selected.albumArtist ?? selected.artist,
              !artist.isEmpty else { return [] }
        return catalog.filter { ($0.albumArtist ?? $0.artist) == artist }
            .sorted { lhs, rhs in
                let albumComparison = (lhs.album ?? "").localizedStandardCompare(rhs.album ?? "")
                return albumComparison == .orderedSame ? albumOrder(lhs, rhs) :
                    albumComparison == .orderedAscending
            }
    }

    private static func albumOrder(_ lhs: LibraryRow, _ rhs: LibraryRow) -> Bool {
        if lhs.discNo != rhs.discNo { return (lhs.discNo ?? Int.max) < (rhs.discNo ?? Int.max) }
        if lhs.trackNo != rhs.trackNo { return (lhs.trackNo ?? Int.max) < (rhs.trackNo ?? Int.max) }
        return precedes(lhs, rhs, columnID: "title", ascending: true)
    }

    static func precedes(_ lhs: LibraryRow, _ rhs: LibraryRow,
                         columnID: String, ascending: Bool) -> Bool {
        let lhsMissing = missing(lhs, columnID: columnID)
        let rhsMissing = missing(rhs, columnID: columnID)
        if lhsMissing != rhsMissing { return !lhsMissing }
        let comparison: ComparisonResult
        switch columnID {
        case "artist": comparison = compare(lhs.artist, rhs.artist)
        case "album": comparison = compare(lhs.album, rhs.album)
        case "albumArtist": comparison = compare(lhs.albumArtist, rhs.albumArtist)
        case "genre": comparison = compare(lhs.genre, rhs.genre)
        case "codec": comparison = compare(lhs.codec, rhs.codec)
        case "trackNo": comparison = compare(lhs.trackNo.map(Double.init), rhs.trackNo.map(Double.init))
        case "discNo": comparison = compare(lhs.discNo.map(Double.init), rhs.discNo.map(Double.init))
        case "year": comparison = compare(lhs.year.map(Double.init), rhs.year.map(Double.init))
        case "duration": comparison = compare(lhs.duration, rhs.duration)
        case "bitrate": comparison = compare(lhs.bitrate.map(Double.init), rhs.bitrate.map(Double.init))
        case "sampleRate": comparison = compare(lhs.sampleRate.map(Double.init), rhs.sampleRate.map(Double.init))
        case "bitDepth": comparison = compare(lhs.bitDepth.map(Double.init), rhs.bitDepth.map(Double.init))
        case "channels": comparison = compare(lhs.channels.map(Double.init), rhs.channels.map(Double.init))
        case "size": comparison = compare(lhs.size > 0 ? Double(lhs.size) : nil,
                                           rhs.size > 0 ? Double(rhs.size) : nil)
        default: comparison = compare(lhs.title ?? lhs.filename, rhs.title ?? rhs.filename)
        }
        if comparison == .orderedSame { return lhs.path < rhs.path }
        return ascending ? comparison == .orderedAscending : comparison == .orderedDescending
    }

    private static func missing(_ row: LibraryRow, columnID: String) -> Bool {
        switch columnID {
        case "artist": return row.artist?.isEmpty != false
        case "album": return row.album?.isEmpty != false
        case "albumArtist": return row.albumArtist?.isEmpty != false
        case "genre": return row.genre?.isEmpty != false
        case "codec": return row.codec?.isEmpty != false
        case "trackNo": return row.trackNo == nil
        case "discNo": return row.discNo == nil
        case "year": return row.year == nil
        case "duration": return row.duration == nil
        case "bitrate": return row.bitrate == nil
        case "sampleRate": return row.sampleRate == nil
        case "bitDepth": return row.bitDepth == nil
        case "channels": return row.channels == nil
        case "size": return row.size <= 0
        default: return false
        }
    }

    private static func compare(_ lhs: String?, _ rhs: String?) -> ComparisonResult {
        let a = lhs?.isEmpty == false ? lhs : nil
        let b = rhs?.isEmpty == false ? rhs : nil
        switch (a, b) {
        case (nil, nil): return .orderedSame
        case (nil, _): return .orderedDescending
        case (_, nil): return .orderedAscending
        case (.some(let valueA), .some(let valueB)):
            return valueA.localizedStandardCompare(valueB)
        }
    }

    private static func compare(_ lhs: Double?, _ rhs: Double?) -> ComparisonResult {
        switch (lhs, rhs) {
        case (nil, nil): return .orderedSame
        case (nil, _): return .orderedDescending
        case (_, nil): return .orderedAscending
        case (.some(let a), .some(let b)):
            if a < b { return .orderedAscending }
            if a > b { return .orderedDescending }
            return .orderedSame
        }
    }
}
