import AppKit

/// Private pasteboard payload for dragging source-aware Library rows into the
/// classic playlist. No token or stream URL is included.
struct LibraryDraggedTrack: Codable {
    static let pasteboardType = NSPasteboard.PasteboardType("com.glowbobbin.library-track")
    let reference: String
    let title: String
    let duration: Double?

    init(row: LibraryRow) {
        reference = row.remoteReference?.playlistEntry ?? row.path
        title = [row.artist, row.title].compactMap { $0 }.joined(separator: " - ")
        duration = row.duration
    }

    func pasteboardItem() -> NSPasteboardItem? {
        guard let data = try? JSONEncoder().encode(self),
              let string = String(data: data, encoding: .utf8) else { return nil }
        let item = NSPasteboardItem()
        item.setString(string, forType: Self.pasteboardType)
        return item
    }

    static func read(from pasteboard: NSPasteboard) -> [LibraryDraggedTrack] {
        (pasteboard.pasteboardItems ?? []).compactMap { item in
            guard let text = item.string(forType: pasteboardType) else { return nil }
            return try? JSONDecoder().decode(Self.self, from: Data(text.utf8))
        }
    }

    var track: Track? {
        let ref: TrackReference
        if let remote = TrackReference(playlistEntry: reference) { ref = remote }
        else if reference.hasPrefix("/") { ref = .file(URL(fileURLWithPath: reference)) }
        else { return nil }
        return Track(reference: ref, title: title.isEmpty ? nil : title, duration: duration)
    }
}
