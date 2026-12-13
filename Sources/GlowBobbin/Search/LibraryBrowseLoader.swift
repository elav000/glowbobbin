import Foundation

struct LibraryBrowseRequest {
    let sort: SortColumn
    let ascending: Bool
    let filter: String?
    let source: LibraryBrowseSource
    let galleryQuery: String
    let viewMode: LibraryViewMode
}

struct LibraryBrowseResult {
    let rows: [LibraryRow]
    let gallery: LibraryGallerySnapshot?
}

/// Serializes expensive SQLite hydration and gallery grouping away from the
/// AppKit thread. Cancelled requests are discarded before they reach the UI.
actor LibraryBrowseLoader {
    private let database: LibraryDatabase

    init(database: LibraryDatabase) { self.database = database }

    func load(_ request: LibraryBrowseRequest) -> LibraryBrowseResult? {
        guard !Task.isCancelled else { return nil }
        let rows = database.browse(sort: request.sort, ascending: request.ascending,
                                   filter: request.filter, limit: 0, source: request.source)
        guard !Task.isCancelled else { return nil }
        let gallery = request.viewMode == .songs ? nil :
            LibraryGallerySnapshot(rows: rows, query: request.galleryQuery)
        guard !Task.isCancelled else { return nil }
        return LibraryBrowseResult(rows: rows, gallery: gallery)
    }
}
