import Foundation

/// Builds `Track` lists from folders and playlist files (.m3u / .m3u8 / .pls).
enum PlaylistImporter {

    /// Turn a set of dropped/opened URLs into tracks. Folders are scanned
    /// recursively, playlist files are parsed, audio files are added directly.
    static func tracks(from urls: [URL]) -> [Track] {
        var result: [Track] = []
        for url in urls {
            result.append(contentsOf: tracks(from: url))
        }
        return result
    }

    static func tracks(from url: URL) -> [Track] {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            return []
        }
        if isDir.boolValue {
            return scanFolder(url)
        }
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "m3u", "m3u8":
            return parseM3U(url)
        case "pls":
            return parsePLS(url)
        default:
            return Track.isSupportedAudio(url) ? [Track(url: url)] : []
        }
    }

    // MARK: Folders

    static func scanFolder(_ folder: URL) -> [Track] {
        let keys: [URLResourceKey] = [.isRegularFileKey]
        guard let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles],
            errorHandler: nil
        ) else { return [] }

        var files: [URL] = []
        for case let item as URL in enumerator {
            if Track.isSupportedAudio(item) {
                files.append(item)
            }
        }
        files.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        return files.map { Track(url: $0) }
    }

    // MARK: Playlist files

    static func parseM3U(_ url: URL) -> [Track] {
        guard let text = readText(url) else { return [] }

        let baseDir = url.deletingLastPathComponent()
        var tracks: [Track] = []
        var pendingTitle: String?

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#") {
                // #EXTINF:duration,Artist - Title
                if line.uppercased().hasPrefix("#EXTINF:"),
                   let comma = line.firstIndex(of: ",") {
                    pendingTitle = String(line[line.index(after: comma)...])
                        .trimmingCharacters(in: .whitespaces)
                }
                continue
            }
            if let reference = TrackReference(playlistEntry: line) {
                tracks.append(Track(reference: reference, title: pendingTitle))
            } else if let entry = resolveEntry(line, baseDir: baseDir) {
                tracks.append(Track(url: entry, title: pendingTitle))
            }
            pendingTitle = nil
        }
        return tracks
    }

    static func parsePLS(_ url: URL) -> [Track] {
        guard let text = readText(url) else { return [] }

        let baseDir = url.deletingLastPathComponent()
        var files: [Int: String] = [:]
        var titles: [Int: String] = [:]

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            let lower = line.lowercased()
            if lower.hasPrefix("file"), let eq = line.firstIndex(of: "=") {
                let idx = trailingInt(from: String(line[line.startIndex..<eq]).dropFirst(4))
                files[idx] = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            } else if lower.hasPrefix("title"), let eq = line.firstIndex(of: "=") {
                let idx = trailingInt(from: String(line[line.startIndex..<eq]).dropFirst(5))
                titles[idx] = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            }
        }

        var tracks: [Track] = []
        for key in files.keys.sorted() {
            guard let entry = files[key], let resolved = resolveEntry(entry, baseDir: baseDir) else { continue }
            tracks.append(Track(url: resolved, title: titles[key]))
        }
        return tracks
    }

    // MARK: Helpers

    private static func readText(_ url: URL) -> String? {
        if let utf8 = try? String(contentsOf: url, encoding: .utf8) { return utf8 }
        return try? String(contentsOf: url, encoding: .isoLatin1)
    }

    private static func trailingInt<S: StringProtocol>(from s: S) -> Int {
        Int(s.trimmingCharacters(in: .whitespaces)) ?? 0
    }

    private static func resolveEntry(_ entry: String, baseDir: URL) -> URL? {
        if let url = URL(string: entry), let scheme = url.scheme {
            return scheme == "http" || scheme == "https" || scheme == "file" ? url : nil
        }
        if entry.hasPrefix("/") {
            return URL(fileURLWithPath: entry)
        }
        return baseDir.appendingPathComponent(entry).standardizedFileURL
    }
}
