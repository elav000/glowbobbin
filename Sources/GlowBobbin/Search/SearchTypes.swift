import Foundation

/// Identifies a search/media source. Streaming providers are added in a later
/// plan; today only the local Library exists.
enum ProviderID: String {
    case library
}

/// The kinds of items a provider can return.
enum SearchKind: String, CaseIterable {
    case song, album, playlist
}

/// An opaque handle a provider uses to expand/resolve a result into `Track`s.
/// For the Library, `handle` is the absolute file path.
struct ProviderItemRef {
    let provider: ProviderID
    let handle: String
}

/// One search hit, tagged with the provider it came from (for the source badge).
struct SearchResult {
    let id: String
    let provider: ProviderID
    let kind: SearchKind
    let title: String
    let subtitle: String?
    let duration: TimeInterval?
    let ref: ProviderItemRef
}

/// A searchable source. `LibraryProvider` is the only conformer in this plan.
protocol SearchProvider: AnyObject {
    var id: ProviderID { get }
    var displayName: String { get }
    var isAvailable: Bool { get }
    func supportedKinds() -> Set<SearchKind>
    func search(_ query: String, kinds: Set<SearchKind>) async -> [SearchResult]
    func tracks(for ref: ProviderItemRef) async -> [Track]
}
