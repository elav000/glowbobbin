import Foundation

/// Navigation metadata only. Source IDs survive nicknames and address changes.
struct MusicShortcut: Codable, Equatable, Identifiable {
    struct Folder: Codable, Equatable { let id: String; let name: String }
    var id = UUID()
    var name: String
    var remote: Bool
    var sourceID: UUID?
    var localOnly = false
    var category: Int
    var libraryID: String?
    var query = ""
    var sort = "title"
    var ascending = true
    var artist: String?
    var album: String?
    var albumArtist: String?
    var playlistID: String?
    var folders: [Folder] = []

    /// Compare the visible destination, excluding the bookmark's name and identity.
    func hasSameDestination(as other: MusicShortcut) -> Bool {
        guard remote == other.remote, sourceID == other.sourceID,
              category == other.category, query == other.query,
              sort == other.sort, ascending == other.ascending else { return false }
        if !remote && localOnly != other.localOnly { return false }
        if remote && category <= 2 && libraryID != other.libraryID { return false }
        switch category {
        case 1: return artist == other.artist
        case 2: return album == other.album && albumArtist == other.albumArtist
        case 3: return playlistID == other.playlistID
        case 4: return folders.map(\.id) == other.folders.map(\.id)
        default: return true
        }
    }
}

final class MusicShortcutStore {
    private let defaults: UserDefaults
    private let key = "glowbobbin.music.shortcuts"
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    func load() -> [MusicShortcut] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([MusicShortcut].self, from: data)) ?? []
    }
    func save(_ shortcuts: [MusicShortcut]) throws {
        defaults.set(try JSONEncoder().encode(shortcuts), forKey: key)
    }
}
