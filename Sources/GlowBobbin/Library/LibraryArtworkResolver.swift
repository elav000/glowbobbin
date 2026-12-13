import AppKit

/// One art path for local files and Jellyfin items. Remote requests carry the
/// Keychain token in the authorization header, never in an image URL.
final class LibraryArtworkResolver {
    private let displayedImages = NSCache<NSString, NSImage>()
    private let local: ArtworkProvider
    private let remote = JellyfinArtworkProvider()

    init(local: ArtworkProvider = ArtworkProvider()) {
        self.local = local
        displayedImages.totalCostLimit = 64 * 1024 * 1024
    }

    static func cacheKey(for row: LibraryRow, maxPixel: CGFloat) -> String {
        if case .jellyfin(let sourceID, let trackID) = row.remoteReference {
            let album = row.albumItemID != nil && row.albumImageTag != nil
            let itemID = album ? row.albumItemID! : trackID
            let tag = album ? row.albumImageTag : row.primaryImageTag
            let width = max(32, min(512, Int(maxPixel.rounded(.up))))
            return "remote:\(sourceID):\(itemID):\(tag ?? ""):\(width)"
        }
        return "local:\(row.path):\(row.mtime):\(row.size):\(Int(maxPixel.rounded(.up)))"
    }

    /// Memory-only lookup for rendering; never reads disk or Keychain on AppKit.
    func cachedThumbnail(for row: LibraryRow, maxPixel: CGFloat) -> NSImage? {
        if row.remoteReference == nil { return local.cachedThumbnail(for: row) }
        return displayedImages.object(forKey: Self.cacheKey(for: row, maxPixel: maxPixel) as NSString)
    }

    func thumbnail(for row: LibraryRow, maxPixel: CGFloat) async -> NSImage? {
        if let image = cachedThumbnail(for: row, maxPixel: maxPixel) { return image }
        if row.path.hasPrefix("/private/tmp/glowbobbin-preview-") { return nil }
        let image: NSImage?
        if row.remoteReference != nil {
            image = await remote.thumbnail(for: row, maxPixel: maxPixel)
        } else {
            image = await local.thumbnail(for: row, maxPixel: maxPixel)
        }
        if let image, row.remoteReference != nil {
            let width = max(1, Int(maxPixel.rounded(.up)))
            displayedImages.setObject(image, forKey: Self.cacheKey(for: row, maxPixel: maxPixel) as NSString,
                                      cost: width * width * 4)
        }
        return image
    }
}

private actor JellyfinArtworkProvider {
    private let session: URLSession = .shared
    private let images = NSCache<NSString, NSImage>()
    private let disk = JellyfinArtworkCache()
    private var missing: Set<String> = []
    private var tokens: [String: String] = [:]

    init() { images.totalCostLimit = 64 * 1024 * 1024 }

    func thumbnail(for row: LibraryRow, maxPixel: CGFloat) async -> NSImage? {
        guard case .jellyfin(let sourceID, let trackID) = row.remoteReference else { return nil }
        let hasAlbumArtwork = row.albumItemID != nil && row.albumImageTag != nil
        let itemID = hasAlbumArtwork ? row.albumItemID! : trackID
        let tag = hasAlbumArtwork ? row.albumImageTag : row.primaryImageTag
        let width = max(32, min(512, Int(maxPixel.rounded(.up))))
        let key = "\(sourceID.uuidString):\(itemID):Primary:\(tag ?? ""):\(width)"
        if let image = images.object(forKey: key as NSString) { return image }
        if missing.contains(key) { return nil }
        if let data = disk.data(sourceID: sourceID, itemID: itemID, imageTag: tag, width: width) {
            if let image = ArtworkProvider.thumbnail(fromData: data, maxPixel: maxPixel) {
                images.setObject(image, forKey: key as NSString, cost: width * width * 4)
                return image
            }
            disk.remove(sourceID: sourceID, itemID: itemID, imageTag: tag, width: width)
        }
        guard let source = JellyfinSourceStore.source(id: sourceID), let userID = source.userID else {
            return nil
        }
        let tokenKey = "\(sourceID.uuidString):\(userID)"
        let token: String
        if let saved = tokens[tokenKey] {
            token = saved
        } else {
            guard let loaded = try? JellyfinTokenStore.load(sourceID: sourceID, userID: userID) else {
                return nil
            }
            tokens[tokenKey] = loaded
            token = loaded
        }
        let request: URLRequest
        do {
            request = try JellyfinClient(source: source).imageRequest(
                itemID: itemID, imageTag: tag, maxWidth: width, token: token)
        } catch { return nil }
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse else { return nil }
        if http.statusCode == 404 { missing.insert(key); return nil }
        guard http.statusCode == 200, data.count <= 8_000_000,
              let image = ArtworkProvider.thumbnail(fromData: data, maxPixel: maxPixel) else {
            return nil
        }
        disk.store(data, sourceID: sourceID, itemID: itemID, imageTag: tag, width: width)
        images.setObject(image, forKey: key as NSString, cost: width * width * 4)
        return image
    }
}
