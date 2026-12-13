import Foundation

/// How fast the mouse wheel scrolls the playlist, as a multiplier on the
/// classic one-row-per-line behaviour (which reads sluggish on a modern
/// trackpad).
enum PlaylistScrollSpeed: String, CaseIterable, Codable {
    case slow, normal, fast, faster

    var label: String {
        rawValue.prefix(1).uppercased() + rawValue.dropFirst()
    }

    var multiplier: CGFloat {
        switch self {
        case .slow:   return 1     // the original behaviour
        case .normal: return 2
        case .fast:   return 3
        case .faster: return 5
        }
    }
}

/// Persists the playlist scroll speed; `defaults` is injectable for tests,
/// matching EQStore / VisSettingsStore / PlaylistSizeStore.
enum PlaylistScrollStore {
    static var defaults: UserDefaults = .standard
    private static let key = "glowbobbin.playlist.scrollSpeed"

    static func load() -> PlaylistScrollSpeed {
        guard let raw = defaults.string(forKey: key),
              let speed = PlaylistScrollSpeed(rawValue: raw) else { return .normal }
        return speed
    }

    static func save(_ speed: PlaylistScrollSpeed) {
        defaults.set(speed.rawValue, forKey: key)
    }
}
