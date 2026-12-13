import Foundation

/// Persists the last-used `.wsz` skin path so it can be restored on launch.
enum SkinStore {
    /// Injectable for tests; production uses the standard defaults.
    static var defaults: UserDefaults = .standard

    private static let pathKey = "glowbobbin.skin.lastPath"
    private static let cacheEnabledKey = "glowbobbin.skin.cacheLoadedSkins"

    static var cacheDirectory: URL = {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("GlowBobbin/Skins", isDirectory: true)
    }()

    /// Enabled by default so skins remain available when their download folder
    /// or removable volume is no longer mounted.
    static var cacheLoadedSkins: Bool {
        get {
            guard defaults.object(forKey: cacheEnabledKey) != nil else { return true }
            return defaults.bool(forKey: cacheEnabledKey)
        }
        set { defaults.set(newValue, forKey: cacheEnabledKey) }
    }

    /// Absolute path of the last successfully loaded skin, if any.
    static func loadPath() -> String? {
        defaults.string(forKey: pathKey)
    }

    static func savePath(_ path: String) {
        defaults.set(path, forKey: pathKey)
    }

    /// Persist a private copy so the original download or removable volume can
    /// disappear without breaking the next launch. The original filename is
    /// retained because playlist window sizes are keyed by skin name.
    static func cache(data: Data, originalURL: URL) -> URL? {
        do {
            try FileManager.default.createDirectory(at: cacheDirectory,
                                                     withIntermediateDirectories: true)
            let destination = cacheDirectory.appendingPathComponent(originalURL.lastPathComponent)
            let temporary = destination.appendingPathExtension("tmp-\(UUID().uuidString)")
            try data.write(to: temporary, options: .atomic)
            if FileManager.default.fileExists(atPath: destination.path) {
                _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary)
            } else {
                try FileManager.default.moveItem(at: temporary, to: destination)
            }
            return destination
        } catch {
            return nil
        }
    }

    /// Forget the remembered skin (e.g. when the user resets to default).
    static func clear() {
        defaults.removeObject(forKey: pathKey)
    }
}
