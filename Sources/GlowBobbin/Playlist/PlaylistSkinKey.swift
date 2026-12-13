import Foundation

/// Derives a stable per-skin key for playlist-size persistence.
/// The coded default skin uses the sentinel "default"; a `.wsz` uses its
/// filename (so the remembered size survives the file moving). Two different
/// skins that share a filename collide — acceptable for a window size.
enum PlaylistSkinKey {
    static func key(forSkinURL url: URL?) -> String {
        guard let url else { return "default" }
        return url.lastPathComponent
    }
}
