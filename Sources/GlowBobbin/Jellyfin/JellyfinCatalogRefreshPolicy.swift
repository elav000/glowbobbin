import Foundation

/// Limits how often reopening a server starts a full catalog reconciliation.
/// The initial load is handled by the browser; this policy covers later opens.
struct JellyfinCatalogRefreshPolicy {
    var minimumInterval: TimeInterval = 5 * 60
    private(set) var lastAttemptAt: Date?

    func shouldRefresh(at now: Date) -> Bool {
        guard let lastAttemptAt else { return true }
        return now.timeIntervalSince(lastAttemptAt) >= minimumInterval
    }

    mutating func began(at now: Date) { lastAttemptAt = now }
    mutating func reset() { lastAttemptAt = nil }
}
