import Foundation

/// Persists the user's Library root folders to `UserDefaults`. Injectable for
/// tests, mirroring `EQStore`/`SkinStore`.
enum LibrarySettingsStore {
    static var defaults: UserDefaults = .standard
    private static let rootsKey = "glowbobbin.library.roots"

    static func roots() -> [URL] {
        let paths = defaults.stringArray(forKey: rootsKey) ?? []
        return paths.map { URL(fileURLWithPath: $0) }
    }

    static func setRoots(_ urls: [URL]) {
        var seen = Set<String>()
        let paths = urls.map(\.path).filter { seen.insert($0).inserted }
        defaults.set(paths, forKey: rootsKey)
    }

    static func addRoot(_ url: URL) {
        setRoots(roots() + [url])
    }

    static func removeRoot(_ url: URL) {
        setRoots(roots().filter { $0.path != url.path })
    }

    // MARK: Online artwork

    private static let fetchArtworkKey = "glowbobbin.library.fetchArtworkOnline"

    /// Off by default: looking art up sends artist/album names to a third
    /// party, which a local player must not do without being asked.
    static var fetchArtworkOnline: Bool {
        get { defaults.bool(forKey: fetchArtworkKey) }
        set { defaults.set(newValue, forKey: fetchArtworkKey) }
    }

    private static let saveArtworkKey = "glowbobbin.library.saveArtworkToFolder"

    /// Also write fetched covers into the album folder as `cover.jpg`, so other
    /// players benefit and the art survives a cache wipe. Off by default: it
    /// writes to the user's music folders, which may well be a network share.
    static var saveArtworkToFolder: Bool {
        get { defaults.bool(forKey: saveArtworkKey) }
        set { defaults.set(newValue, forKey: saveArtworkKey) }
    }
    /// Opt-in extraction of embedded JPEG/PNG covers into music folders.
    static var saveEmbeddedArtworkToFolder: Bool {
        get { defaults.bool(forKey: "glowbobbin.library.saveEmbeddedArtworkToFolder") }
        set { defaults.set(newValue, forKey: "glowbobbin.library.saveEmbeddedArtworkToFolder") }
    }

}
