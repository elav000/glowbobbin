import CryptoKit
import Foundation

enum JellyfinCacheDirectory {
    static func sizeInBytes(at directory: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    static func clear(_ directory: URL, logMessage: String) {
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        do { try FileManager.default.removeItem(at: directory) }
        catch { AppLog.write("jellyfin", logMessage) }
    }
}

/// Persistent image bytes for Jellyfin artwork. The catalog already stores the
/// item IDs and image tags needed to derive a cache key, so it never needs to
/// contain local file paths.
struct JellyfinArtworkCache {
    static var defaults: UserDefaults = .standard
    private static let enabledKey = "glowbobbin.jellyfin.cacheArtwork"

    static let defaultDirectory = FileManager.default.urls(
        for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("GlowBobbin/JellyfinArtwork", isDirectory: true)

    static var isEnabled: Bool {
        get {
            guard defaults.object(forKey: enabledKey) != nil else { return true }
            return defaults.bool(forKey: enabledKey)
        }
        set { defaults.set(newValue, forKey: enabledKey) }
    }

    let directory: URL

    init(directory: URL = defaultDirectory) {
        self.directory = directory
    }

    func data(sourceID: UUID, itemID: String, imageTag: String?, width: Int) -> Data? {
        guard Self.isEnabled else { return nil }
        return try? Data(contentsOf: file(sourceID: sourceID, itemID: itemID,
                                          imageTag: imageTag, width: width))
    }

    func store(_ data: Data, sourceID: UUID, itemID: String,
               imageTag: String?, width: Int) {
        guard Self.isEnabled else { return }
        let itemDirectory = itemDirectory(sourceID: sourceID, itemID: itemID)
        do {
            try FileManager.default.createDirectory(at: itemDirectory,
                                                     withIntermediateDirectories: true)
            let currentTag = digest(imageTag ?? "untagged") + "-"
            if let files = try? FileManager.default.contentsOfDirectory(
                at: itemDirectory, includingPropertiesForKeys: nil) {
                for file in files where !file.lastPathComponent.hasPrefix(currentTag) {
                    try? FileManager.default.removeItem(at: file)
                }
            }
            try data.write(to: file(sourceID: sourceID, itemID: itemID,
                                    imageTag: imageTag, width: width), options: .atomic)
        } catch {
            AppLog.write("jellyfin", "Could not cache Jellyfin artwork")
        }
    }

    func remove(sourceID: UUID, itemID: String, imageTag: String?, width: Int) {
        try? FileManager.default.removeItem(at: file(sourceID: sourceID, itemID: itemID,
                                                     imageTag: imageTag, width: width))
    }

    func sizeInBytes() -> Int64 {
        JellyfinCacheDirectory.sizeInBytes(at: directory)
    }

    func clear() {
        JellyfinCacheDirectory.clear(directory,
            logMessage: "Could not clear Jellyfin artwork cache")
    }

    func delete(sourceID: UUID) {
        let sourceDirectory = directory.appendingPathComponent(sourceID.uuidString,
                                                                isDirectory: true)
        guard FileManager.default.fileExists(atPath: sourceDirectory.path) else { return }
        do { try FileManager.default.removeItem(at: sourceDirectory) }
        catch { AppLog.write("jellyfin", "Could not remove cached Jellyfin artwork") }
    }

    private func file(sourceID: UUID, itemID: String,
                      imageTag: String?, width: Int) -> URL {
        itemDirectory(sourceID: sourceID, itemID: itemID)
            .appendingPathComponent("\(digest(imageTag ?? "untagged"))-\(max(1, width)).image")
    }

    private func itemDirectory(sourceID: UUID, itemID: String) -> URL {
        directory.appendingPathComponent(sourceID.uuidString, isDirectory: true)
            .appendingPathComponent(digest(itemID), isDirectory: true)
    }

    private func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
