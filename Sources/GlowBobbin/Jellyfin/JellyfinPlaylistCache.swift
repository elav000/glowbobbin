import Foundation

/// Last known server playlists and their ordered entries. This cache contains
/// metadata and stable IDs only; tokens remain in Keychain.
actor JellyfinPlaylistCache {
    struct Entry: Codable {
        let entryID: String
        let item: JellyfinClient.CatalogItem

        init(_ value: JellyfinClient.PlaylistEntry) {
            entryID = value.playlistItemID
            item = value.item
        }
    }

    struct Snapshot: Codable {
        let sourceID: UUID
        let serverID: String?
        let userID: String
        var playlists: [JellyfinClient.ServerPlaylist]
        var entriesByPlaylistID: [String: [Entry]]
    }

    static let defaultDirectory = FileManager.default.urls(
        for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("GlowBobbin/JellyfinPlaylists", isDirectory: true)

    private let directory: URL

    init(directory: URL = defaultDirectory) {
        self.directory = directory
    }

    private func file(sourceID: UUID) -> URL {
        Self.file(sourceID: sourceID, directory: directory)
    }

    private static func file(sourceID: UUID, directory: URL) -> URL {
        directory.appendingPathComponent(sourceID.uuidString).appendingPathExtension("json")
    }

    func load(source: JellyfinSource, userID: String) -> Snapshot? {
        guard let data = try? Data(contentsOf: file(sourceID: source.id)),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data),
              snapshot.sourceID == source.id,
              snapshot.serverID == source.serverID,
              snapshot.userID == userID else { return nil }
        return snapshot
    }

    func savePlaylists(_ playlists: [JellyfinClient.ServerPlaylist],
                       source: JellyfinSource, userID: String) {
        var snapshot = load(source: source, userID: userID) ?? empty(source: source, userID: userID)
        snapshot.playlists = playlists
        let validIDs = Set(playlists.map(\.id))
        snapshot.entriesByPlaylistID = snapshot.entriesByPlaylistID.filter {
            validIDs.contains($0.key)
        }
        write(snapshot)
    }

    func saveEntries(_ entries: [JellyfinClient.PlaylistEntry], playlistID: String,
                     source: JellyfinSource, userID: String) {
        var snapshot = load(source: source, userID: userID) ?? empty(source: source, userID: userID)
        snapshot.entriesByPlaylistID[playlistID] = entries.map(Entry.init)
        write(snapshot)
    }

    private func empty(source: JellyfinSource, userID: String) -> Snapshot {
        Snapshot(sourceID: source.id, serverID: source.serverID, userID: userID,
                 playlists: [], entriesByPlaylistID: [:])
    }

    private func write(_ snapshot: Snapshot) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(snapshot).write(to: file(sourceID: snapshot.sourceID),
                                                      options: .atomic)
        } catch {
            AppLog.write("jellyfin", "Could not cache Jellyfin playlists")
        }
    }

    static func delete(sourceID: UUID, directory: URL = defaultDirectory) {
        let url = file(sourceID: sourceID, directory: directory)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do { try FileManager.default.removeItem(at: url) }
        catch { AppLog.write("jellyfin", "Could not remove Jellyfin playlist cache") }
    }

    static func sizeInBytes(directory: URL = defaultDirectory) -> Int64 {
        JellyfinCacheDirectory.sizeInBytes(at: directory)
    }

    static func clear(directory: URL = defaultDirectory) {
        JellyfinCacheDirectory.clear(directory,
            logMessage: "Could not clear Jellyfin playlist cache")
    }
}
