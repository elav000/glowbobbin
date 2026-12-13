import Foundation

/// Writes a playlist to Extended M3U. File URLs are written as filesystem
/// paths; remote URLs as their absolute string, so both round-trip through
/// `PlaylistImporter`.
enum PlaylistWriter {
    static func m3uString(for tracks: [Track]) -> String {
        var out = "#EXTM3U\n"
        for t in tracks {
            let secs = t.duration.map { Int($0) } ?? -1
            out += "#EXTINF:\(secs),\(t.displayTitle)\n"
            out += t.reference.playlistEntry + "\n"
        }
        return out
    }

    static func write(_ tracks: [Track], to url: URL) throws {
        try m3uString(for: tracks).write(to: url, atomically: true, encoding: .utf8)
    }

}
