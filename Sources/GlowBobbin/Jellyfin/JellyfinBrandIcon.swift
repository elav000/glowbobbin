import AppKit

/// Official Jellyfin mark, scaled for compact source labels.
enum JellyfinBrandIcon {
    private static let icon = load("JellyfinIcon")

    static var image: NSImage? { icon }

    private static func load(_ name: String) -> NSImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "png"),
              let image = NSImage(contentsOf: url) else { return nil }
        image.size = NSSize(width: 16, height: 16)
        return image
    }
}
