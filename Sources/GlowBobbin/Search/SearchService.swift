import Foundation

/// Fans a query across providers and merges the badged results. Concurrency-safe
/// per call; providers run concurrently and are concatenated in registry order.
final class SearchService {
    private let providers: [SearchProvider]

    init(providers: [SearchProvider]) {
        self.providers = providers
    }

    var availableProviders: [SearchProvider] { providers.filter(\.isAvailable) }

    func search(_ query: String, scope: Set<ProviderID>, kinds: Set<SearchKind>) async -> [SearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let targets = providers.filter { $0.isAvailable && scope.contains($0.id) }

        // Preserve registry order while running concurrently.
        var byIndex = [Int: [SearchResult]]()
        await withTaskGroup(of: (Int, [SearchResult]).self) { group in
            for (index, provider) in targets.enumerated() {
                let effective = kinds.intersection(provider.supportedKinds())
                guard !effective.isEmpty else { continue }
                group.addTask { (index, await provider.search(trimmed, kinds: effective)) }
            }
            for await (index, results) in group { byIndex[index] = results }
        }
        return targets.indices.flatMap { byIndex[$0] ?? [] }
    }
}
