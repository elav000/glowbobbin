import Foundation
import CoreGraphics

/// Persists the playlist window's size **per skin**, so each skin remembers its
/// own size. Injectable `defaults` for hermetic tests.
enum PlaylistSizeStore {
    static var defaults: UserDefaults = .standard

    private static func widthKey(_ skin: String) -> String { "glowbobbin.playlist.size.\(skin).width" }
    private static func heightKey(_ skin: String) -> String { "glowbobbin.playlist.size.\(skin).height" }

    /// The saved size for `skin`, or nil when unset or non-positive.
    static func loadSize(forSkin skin: String) -> CGSize? {
        let w = defaults.double(forKey: widthKey(skin))
        let h = defaults.double(forKey: heightKey(skin))
        guard w > 0, h > 0 else { return nil }
        return CGSize(width: w, height: h)
    }

    static func saveSize(_ size: CGSize, forSkin skin: String) {
        defaults.set(Double(size.width), forKey: widthKey(skin))
        defaults.set(Double(size.height), forKey: heightKey(skin))
    }

    static func clear(forSkin skin: String) {
        defaults.removeObject(forKey: widthKey(skin))
        defaults.removeObject(forKey: heightKey(skin))
    }
}
