import AppKit
import AVFoundation
import ImageIO

/// Loads album-art thumbnails for Library rows: shared folder cover first
/// (`cover`/`folder`/`front` .jpg/.jpeg/.png), then embedded artwork
/// (FLAC `PICTURE` / ID3 `APIC` / iTunes `covr`). Results are downscaled via
/// ImageIO (thread-safe, decodes only a thumbnail) and cached in memory — no
/// image data is ever stored in the SQLite index.
final class ArtworkProvider {
    /// Injectable so tests can supply embedded-art bytes without real audio.
    typealias EmbeddedReader = @Sendable (URL) async -> Data?

    private let embeddedReader: EmbeddedReader
    private let fetcher: AlbumArtFetcher
    private let thumbCache = NSCache<NSString, NSImage>()   // key: track path
    private let folderCache = NSCache<NSString, NSImage>()  // key: directory path

    init(embeddedReader: @escaping EmbeddedReader = ArtworkProvider.liveEmbeddedReader,
         fetcher: AlbumArtFetcher = AlbumArtFetcher()) {
        self.embeddedReader = embeddedReader
        self.fetcher = fetcher
        thumbCache.countLimit = 1000
        folderCache.countLimit = 300
    }

    /// Reads native FLAC pictures, then falls back to AVFoundation metadata.
    static let liveEmbeddedReader: EmbeddedReader = { url in
        if url.pathExtension.lowercased() == "flac",
           let data = FLACArtworkReader.read(from: url) { return data }
        if url.pathExtension.lowercased() == "wav",
           let data = WAVTagReader.read(from: url)?.artwork { return data }
        let asset = AVURLAsset(url: url)
        guard let items = try? await asset.load(.commonMetadata) else { return nil }
        for item in items where item.commonKey == .commonKeyArtwork {
            if let data = try? await item.load(.dataValue) { return data }
        }
        return nil
    }

    /// The first cover image in `directory`: named `cover`/`folder`/`front`
    /// (case-insensitive, jpg/jpeg/png) if present, otherwise the alphabetically
    /// first image file in the folder — which catches the common rip convention
    /// of a `00-<album>.jpg` cover that sorts ahead of the tracks. Pure & testable.
    static func folderImageURL(in directory: URL) -> URL? {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil) else { return nil }
        let imageExts: Set<String> = ["jpg", "jpeg", "png"]
        var byName: [String: URL] = [:]
        var images: [URL] = []
        for url in entries {
            byName[url.lastPathComponent.lowercased()] = url
            if imageExts.contains(url.pathExtension.lowercased()) { images.append(url) }
        }
        for base in ["cover", "folder", "front"] {
            for ext in ["jpg", "jpeg", "png"] {
                if let url = byName["\(base).\(ext)"] { return url }
            }
        }
        return images.min { $0.lastPathComponent.lowercased() < $1.lastPathComponent.lowercased() }
    }

    /// A downscaled thumbnail for the row (cached). `maxPixel` is the largest
    /// pixel dimension (pass point-size × screen scale for crispness).
    func thumbnail(for row: LibraryRow, maxPixel: CGFloat) async -> NSImage? {
        let key = row.path as NSString
        if let cached = thumbCache.object(forKey: key) { return cached }

        // 1. Folder cover (decoded once per directory).
        let dir = URL(fileURLWithPath: row.path).deletingLastPathComponent()
        let dirKey = dir.path as NSString
        if let cachedFolder = folderCache.object(forKey: dirKey) {
            thumbCache.setObject(cachedFolder, forKey: key)
            return cachedFolder
        }
        if let url = ArtworkProvider.folderImageURL(in: dir),
           let image = ArtworkProvider.thumbnail(fromURL: url, maxPixel: maxPixel) {
            folderCache.setObject(image, forKey: dirKey)
            thumbCache.setObject(image, forKey: key)
            return image
        }

        // 2. Embedded artwork when no folder image is available.
        if let data = await embeddedReader(URL(fileURLWithPath: row.path)),
           let image = ArtworkProvider.thumbnail(fromData: data, maxPixel: maxPixel) {
            if LibrarySettingsStore.saveEmbeddedArtworkToFolder,
               Self.writeEmbeddedCover(data, to: dir) {
                folderCache.setObject(image, forKey: dirKey)
            }
            thumbCache.setObject(image, forKey: key)
            return image
        }

        // 3. Art fetched on an earlier run, straight from disk. Deliberately
        // *not* gated on the opt-in: the file only exists because a fetch was
        // already authorized, and skipping it would hide art we already have.
        if let artist = row.albumArtist ?? row.artist, let album = row.album,
           let data = fetcher.cachedArtwork(artist: artist, album: album),
           let image = ArtworkProvider.thumbnail(fromData: data, maxPixel: maxPixel) {
            folderCache.setObject(image, forKey: dirKey)
            thumbCache.setObject(image, forKey: key)
            return image
        }

        // 4. Network lookup — opt-in.
        if let image = await onlineArtwork(for: row, maxPixel: maxPixel) {
            return image
        }
        return nil
    }

    /// Fetch cover art from the network. `force` bypasses the opt-in for an
    /// explicit per-track request from the Library's context menu — asking for
    /// it *is* the consent.
    @discardableResult
    func onlineArtwork(for row: LibraryRow, maxPixel: CGFloat, force: Bool = false) async -> NSImage? {
        guard force || LibrarySettingsStore.fetchArtworkOnline else { return nil }
        let artist = row.albumArtist ?? row.artist
        guard AlbumArtLookup.isQueryable(artist: artist, album: row.album),
              let artist, let album = row.album else { return nil }
        guard let data = await fetcher.artwork(artist: artist, album: album,
                                               ignoringCachedMiss: force) else { return nil }
        guard let image = ArtworkProvider.thumbnail(fromData: data, maxPixel: maxPixel) else {
            return nil
        }
        // Cache in memory so the table shows it on the next reload.
        let dir = URL(fileURLWithPath: row.path).deletingLastPathComponent()
        folderCache.setObject(image, forKey: dir.path as NSString)
        thumbCache.setObject(image, forKey: row.path as NSString)
        if LibrarySettingsStore.saveArtworkToFolder {
            ArtworkProvider.writeCover(data, to: dir)
        }
        return image
    }

    /// Preserve original JPEG/PNG bytes and their correct extension. The exclusive
    /// write protects existing files even when multiple rows finish concurrently.
    @discardableResult
    static func writeEmbeddedCover(_ data: Data, to directory: URL) -> Bool {
        guard folderImageURL(in: directory) == nil,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String? else { return false }
        let ext: String
        switch type {
        case "public.jpeg": ext = "jpg"
        case "public.png": ext = "png"
        default: return false
        }
        do {
            try data.write(to: directory.appendingPathComponent("cover." + ext),
                           options: .withoutOverwriting)
            return true
        } catch {
            AppLog.write("art", "could not save embedded cover: \(error.localizedDescription)")
            return false
        }
    }

    /// Write a fetched cover into the album folder so other players pick it up.
    /// Never clobbers an existing cover.
    static func writeCover(_ data: Data, to directory: URL) {
        let target = directory.appendingPathComponent("cover.jpg")
        guard folderImageURL(in: directory) == nil,
              !FileManager.default.fileExists(atPath: target.path) else {
            AppLog.write("art", "cover already present in \(directory.lastPathComponent), not writing")
            return
        }
        do {
            try data.write(to: target, options: .atomic)
            AppLog.write("art", "wrote cover.jpg to \(directory.lastPathComponent)")
        } catch {
            AppLog.write("art", "could not write cover.jpg to \(directory.lastPathComponent): \(error.localizedDescription)")
        }
    }

    /// Memory-only lookup for cell configuration; honors the same invalidation as loading.
    func cachedThumbnail(for row: LibraryRow) -> NSImage? {
        thumbCache.object(forKey: row.path as NSString)
    }

    /// Drop cached thumbnails so a forced refetch is visible immediately.
    func invalidate(row: LibraryRow) {
        thumbCache.removeObject(forKey: row.path as NSString)
        let dir = URL(fileURLWithPath: row.path).deletingLastPathComponent().path
        folderCache.removeObject(forKey: dir as NSString)
    }

    // MARK: - ImageIO thumbnailing (thread-safe, thumbnail-only decode)

    static func thumbnail(fromData data: Data, maxPixel: CGFloat) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return thumbnail(from: source, maxPixel: maxPixel)
    }

    static func thumbnail(fromURL url: URL, maxPixel: CGFloat) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return thumbnail(from: source, maxPixel: maxPixel)
    }

    private static func thumbnail(from source: CGImageSource, maxPixel: CGFloat) -> NSImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, maxPixel),
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
}
