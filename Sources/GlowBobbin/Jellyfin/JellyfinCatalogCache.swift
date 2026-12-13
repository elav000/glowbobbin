import Foundation

/// A read-only snapshot for the remote picker. Entries are never imported into
/// GlowBobbin's Library just because they appear here.
struct JellyfinCatalogCache {
    struct Snapshot: Codable {
        let sourceID: UUID
        let serverID: String?
        let userID: String
        let fetchedAt: Date
        let items: [JellyfinClient.CatalogItem]
        let libraries: [JellyfinClient.MusicLibrary]?
        let failedLibraries: [String: String]?
    }

    let directory: URL

    init(directory: URL = FileManager.default.urls(for: .applicationSupportDirectory,
                                                    in: .userDomainMask)[0]
        .appendingPathComponent("GlowBobbin/JellyfinCatalog", isDirectory: true)) {
        self.directory = directory
    }

    private func file(sourceID: UUID) -> URL {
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

    static func merging(_ cached: [JellyfinClient.CatalogItem],
                        changes: [JellyfinClient.CatalogItem]) -> [JellyfinClient.CatalogItem] {
        var result = cached
        var positions = Dictionary(uniqueKeysWithValues: cached.enumerated().map { ($0.element.id, $0.offset) })
        for item in changes {
            if let index = positions[item.id] { result[index] = item }
            else {
                positions[item.id] = result.count
                result.append(item)
            }
        }
        return result
    }

    func save(items: [JellyfinClient.CatalogItem], source: JellyfinSource, userID: String,
              libraries: [JellyfinClient.MusicLibrary] = [],
              failedLibraries: [String: String] = [:],
              fetchedAt: Date = Date()) {
        let snapshot = Snapshot(sourceID: source.id, serverID: source.serverID,
                                userID: userID, fetchedAt: fetchedAt, items: items,
                                libraries: libraries, failedLibraries: failedLibraries)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(snapshot).write(to: file(sourceID: source.id), options: .atomic)
        } catch {
            AppLog.write("jellyfin", "Could not cache the remote catalog: \(error.localizedDescription)")
        }
    }

    func delete(sourceID: UUID) {
        let url = file(sourceID: sourceID)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do { try FileManager.default.removeItem(at: url) }
        catch { AppLog.write("jellyfin", "Could not remove the remote catalog cache") }
    }

    func sizeInBytes() -> Int64 {
        JellyfinCacheDirectory.sizeInBytes(at: directory)
    }

    func clear() {
        JellyfinCacheDirectory.clear(directory,
            logMessage: "Could not clear Jellyfin catalog cache")
    }
}
