import Foundation

struct JellyfinCatalogLoadOutcome {
    let items: [JellyfinClient.CatalogItem]
    let failures: [String: String]
    let missingLibraryIDs: Set<String>
}

/// Reconciles each Jellyfin music library independently. One broken server
/// view must not discard fresh results from other libraries or the last saved
/// rows for the view that failed.
enum JellyfinCatalogLoader {
    static func load(libraries: [JellyfinClient.MusicLibrary],
                     baseline: [JellyfinClient.CatalogItem],
                     fetch: (JellyfinClient.MusicLibrary) async throws -> [JellyfinClient.CatalogItem])
        async throws -> JellyfinCatalogLoadOutcome {
        var refreshed: [JellyfinClient.CatalogItem] = []
        var failures: [String: String] = [:]
        var missingLibraryIDs = Set<String>()
        for library in libraries {
            try Task.checkCancellation()
            do {
                refreshed += try await fetch(library)
            } catch JellyfinError.httpStatus(404) {
                missingLibraryIDs.insert(library.id)
            } catch {
                try Task.checkCancellation()
                failures[library.id] = reason(for: error)
            }
        }

        let retained = baseline.filter { item in
            item.glowBobbinLibraryID.map { failures[$0] != nil } ?? false
        }
        var seen = Set<String>()
        let items = (refreshed + retained).filter { seen.insert($0.id).inserted }
        return JellyfinCatalogLoadOutcome(items: items, failures: failures,
                                           missingLibraryIDs: missingLibraryIDs)
    }

    static func reason(for error: Error) -> String {
        switch error {
        case JellyfinError.httpStatus(let code): return "HTTP \(code)"
        case JellyfinError.network: return "network error"
        default: return "unexpected response"
        }
    }

    static func connectionMessage(libraries: [JellyfinClient.MusicLibrary],
                                  failures: [String: String],
                                  selectedLibraryID: String?,
                                  hasVisibleItems: Bool) -> String {
        if let selectedLibraryID, let reason = failures[selectedLibraryID] {
            let name = libraries.first { $0.id == selectedLibraryID }?.name ?? "This music library"
            let verb = hasVisibleItems ? "refresh" : "load"
            return "Could not \(verb) \(name) (\(reason))."
        }
        guard selectedLibraryID == nil, !failures.isEmpty else { return "" }
        if libraries.count == 1 { return "The music library could not be refreshed." }
        return "\(failures.count) of \(libraries.count) music libraries could not be refreshed."
    }

    static func statusSuffix(failures: [String: String],
                             selectedLibraryID: String?, hasVisibleItems: Bool) -> String {
        guard let selectedLibraryID, let reason = failures[selectedLibraryID] else { return "" }
        return hasVisibleItems
            ? " Showing saved results; refresh failed (\(reason))."
            : " No catalog data is available because this library failed to load (\(reason))."
    }
}
