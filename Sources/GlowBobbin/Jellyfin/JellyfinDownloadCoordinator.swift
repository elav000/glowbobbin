import Foundation

/// Serial downloads keep album requests from saturating a server or disk.
final class JellyfinDownloadCoordinator {
    private struct Job { let id = UUID(); let row: LibraryRow; let reference: TrackReference }
    private let downloads: JellyfinDownloads
    private let requestProvider: (TrackReference) throws -> URLRequest
    private let transfer: (URLRequest) async throws -> (URL, URLResponse)
    init(downloads: JellyfinDownloads = .shared,
         requestProvider: ((TrackReference) throws -> URLRequest)? = nil,
         transfer: @escaping (URLRequest) async throws -> (URL, URLResponse) = {
             try await URLSession.shared.download(for: $0)
         }) {
        self.downloads = downloads
        self.transfer = transfer
        self.requestProvider = requestProvider ?? { reference in
            guard case .jellyfin(let sourceID, let itemID) = reference,
                  let source = JellyfinSourceStore.source(id: sourceID), let user = source.userID,
                  let token = try JellyfinTokenStore.load(sourceID: sourceID, userID: user) else {
                throw JellyfinError.missingToken
            }
            var request = try JellyfinClient(source: source).downloadRequest(itemID: itemID, token: token)
            request.timeoutInterval = 3600
            return request
        }
    }
    private var queue: [Job] = []
    private var current: Job?
    private var task: Task<Void, Never>?
    private var completed = 0
    private var failed = 0
    private var lastFailure = ""
    private var total = 0
    var onChange: (() -> Void)?
    private(set) var status = ""

    func state(for rows: [LibraryRow]) -> String {
        let refs = rows.compactMap(\.remoteReference)
        guard !refs.isEmpty else { return "" }
        if refs.contains(where: { ref in current?.reference == ref || queue.contains { $0.reference == ref } }) {
            return "Downloading…"
        }
        return refs.allSatisfy { downloads.localURL(for: $0) != nil } ? "Downloaded" : "Download"
    }

    func download(_ rows: [LibraryRow]) {
        if current == nil && queue.isEmpty { completed = 0; failed = 0; total = 0; lastFailure = "" }
        for row in rows {
            guard let ref = row.remoteReference, case .jellyfin = ref,
                  downloads.localURL(for: ref) == nil,
                  current?.reference != ref, !queue.contains(where: { $0.reference == ref }) else { continue }
            queue.append(Job(row: row, reference: ref))
            total += 1
        }
        pump()
        onChange?()
    }

    func remove(_ rows: [LibraryRow]) {
        let refs = Set(rows.compactMap(\.remoteReference))
        let wasDownloading = current.map { refs.contains($0.reference) } == true || queue.contains { refs.contains($0.reference) }
        let queued = queue.count
        queue.removeAll { refs.contains($0.reference) }
        total -= queued - queue.count
        if let current, refs.contains(current.reference) { task?.cancel() }
        if wasDownloading {
            status = "Download cancelled · Completed songs kept"
            onChange?()
            return
        }
        var errors = 0
        for ref in refs { do { try downloads.remove(ref) } catch { errors += 1 } }
        status = errors == 0 ? "Download removed" : "Could not remove \(errors) downloads"
        onChange?()
    }

    func removeAll() {
        queue.removeAll()
        task?.cancel()
        do { try downloads.removeAll(); status = "All downloads removed" }
        catch { status = "Could not remove all downloads" }
        onChange?()
    }

    private func pump() {
        guard current == nil else { return }
        guard !queue.isEmpty else {
            status = failed > 0 ? "\(completed) downloaded · \(failed) failed. \(lastFailure)" : "\(completed) downloaded"
            onChange?()
            return
        }
        let job = queue.removeFirst()
        current = job
        status = "Downloading \(completed + failed + 1) of \(total)…"
        onChange?()
        let downloads = downloads, transfer = transfer, requestProvider = requestProvider
        task = Task { [weak self] in
            var success = false
            var cancelled = false
            var failureMessage = ""
            do {
                let request = try requestProvider(job.reference)
                let work = Task.detached(priority: .utility) { [downloads, transfer] in
                    try await downloads.download(reference: job.reference, request: request,
                        container: job.row.codec, title: job.row.title, artist: job.row.artist,
                        duration: job.row.duration, transfer: transfer)
                }
                try await withTaskCancellationHandler(operation: { try await work.value }, onCancel: { work.cancel() })
                cancelled = Task.isCancelled
                success = !cancelled
            } catch {
                cancelled = Task.isCancelled
                if !cancelled {
                    switch error {
                    case JellyfinError.missingToken: failureMessage = "Sign in to Jellyfin to download."
                    case JellyfinError.httpStatus(401): failureMessage = "Sign in to Jellyfin again."
                    case JellyfinError.httpStatus(403): failureMessage = "The server denied this download."
                    default: failureMessage = "Check the connection and available disk space, then retry."
                    }
                    AppLog.write("jellyfin", "Download failed; audio was not saved.")
                }
            }
            await MainActor.run { [weak self, success, cancelled, failureMessage] in
                guard let self, self.current?.id == job.id else { return }
                if success { self.completed += 1 }
                else if !cancelled { self.failed += 1; self.lastFailure = failureMessage }
                if cancelled { self.total -= 1 }
                self.current = nil
                self.task = nil
                self.pump()
            }
        }
    }
}
