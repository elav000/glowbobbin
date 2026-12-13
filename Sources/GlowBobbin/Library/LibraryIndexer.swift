// Sources/GlowBobbin/Library/LibraryIndexer.swift
import Foundation

/// Populates and refreshes the Library index from user-configured root folders.
/// Fast pass only stats files (path/size/mtime); tags are read lazily elsewhere.
final class LibraryIndexer {
    private let database: LibraryDatabase

    init(database: LibraryDatabase) {
        self.database = database
    }

    /// Walk roots and upsert new/changed audio files (placeholder metadata).
    func indexRoots(_ roots: [URL]) {
        for root in roots where isReachable(root) {
            for file in audioFiles(under: root) {
                guard !Task.isCancelled else { return }
                indexIfNeeded(file, root: root)
            }
        }
    }

    /// Fast pass, then prune DB rows for files that vanished — but only under
    /// reachable roots. An unmounted/absent root is skipped entirely so it never
    /// wipes its rows.
    func refreshRoots(_ roots: [URL]) {
        for root in roots where isReachable(root) {
            var seen = Set<String>()
            for file in audioFiles(under: root) {
                guard !Task.isCancelled else { return }
                indexIfNeeded(file, root: root)
                seen.insert(file.path)
            }
            guard !Task.isCancelled else { return }
            for path in database.paths(underRoot: root.path) where !seen.contains(path) {
                if !FileManager.default.fileExists(atPath: path) {
                    database.delete(path: path)
                }
            }
        }
    }

    // MARK: Internals

    private func isReachable(_ root: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: root.path, isDirectory: &isDir) && isDir.boolValue
    }

    /// Returns audio file URLs with paths rooted at `root` (no symlink resolution),
    /// so the stored paths match the user-supplied root prefix.
    private func audioFiles(under root: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let e = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .producesRelativePathURLs], errorHandler: nil
        ) else { return [] }
        var files: [URL] = []
        for case let rel as URL in e {
            guard !Task.isCancelled else { break }
            let abs = root.appendingPathComponent(rel.relativePath)
            if Track.isSupportedAudio(abs) { files.append(abs) }
        }
        return files
    }

    private func fileStat(_ url: URL) -> (size: Int64, mtime: Int64) {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let size = Int64(values?.fileSize ?? 0)
        let mtime = Int64(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)
        return (size, mtime)
    }

    private func indexIfNeeded(_ file: URL, root: URL) {
        let (size, mtime) = fileStat(file)
        if let existing = database.stat(path: file.path),
           existing.size == size, existing.mtime == mtime {
            return                                       // unchanged: keep enrichment
        }
        let name = file.lastPathComponent
        let row = LibraryRow(
            path: file.path, root: root.path, filename: name,
            artist: nil, albumArtist: nil, album: nil,
            title: file.deletingPathExtension().lastPathComponent,
            trackNo: nil, discNo: nil, year: nil, genre: nil,
            duration: nil, size: size, mtime: mtime, tagsRead: 0)
        database.upsert(row)
    }
}
