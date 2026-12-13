// Sources/GlowBobbin/Library/LibraryScanner.swift
import Foundation

struct ScanProgress {
    var indexed: Int
    var tagged: Int
    var failed: Int
    var total: Int
    var finished: Bool = false
    var indexing: Bool = false
    var cancelled: Bool = false
    var interrupted: Bool = false
    var readersBusy: Bool = false
    var pending: Int = 0

    var statusText: String {
        if cancelled { return "Scan cancelled — \(tagged) tagged, \(failed) failed" }
        if interrupted { return "Scan stopped — folder unavailable" }
        if readersBusy { return "Scan stopped — tag readers still busy" }
        if finished { return "Scan complete — \(tagged) tagged, \(failed) failed · \(indexed) tracks" }
        if indexing { return "Scanning folders…" }
        return "Scanning tags: \(tagged + failed) of \(pending) · \(failed) failed"
    }
}

final class LibraryScanner {
    private let db: LibraryDatabase
    private let tagReader: TagReader
    private let maxConcurrent: Int
    private let perAssetTimeout: TimeInterval
    private let readLimiter: TagReadLimiter

    var onProgress: ((ScanProgress) -> Void)? {
        didSet {
            if let lastProgress { onProgress?(lastProgress) }
        }
    }

    private(set) var lastProgress: ScanProgress?
    private var task: Task<Void, Never>?

    private func emit(_ progress: ScanProgress) {
        lastProgress = progress
        onProgress?(progress)
    }

    init(database: LibraryDatabase,
         tagReader: @escaping TagReader = AudioTagReader.live,
         maxConcurrent: Int = 3,
         perAssetTimeout: TimeInterval = 20) {
        self.db = database
        self.tagReader = tagReader
        self.maxConcurrent = max(1, maxConcurrent)
        self.perAssetTimeout = perAssetTimeout
        self.readLimiter = TagReadLimiter(capacity: max(1, maxConcurrent))
    }

    /// Indexing runs at `.utility` so it yields to playback. At default
    /// priority a big scan starves the main thread and saturates the same
    /// volume the audio files are streaming from, which cuts playback.
    func scan(roots: [URL]) {
        let previous = task
        previous?.cancel()
        task = Task(priority: .utility) { [weak self] in
            await previous?.value
            await self?.runScan(roots: roots, resetFailed: false)
        }
    }

    func rescan(roots: [URL]) {
        let previous = task
        previous?.cancel()
        task = Task(priority: .utility) { [weak self] in
            await previous?.value
            await self?.runScan(roots: roots, resetFailed: true)
        }
    }

    /// Re-read tags only for indexed files whose size or modification time
    /// changed since the last scan. This checks known paths directly and does
    /// not recursively walk the roots, which is substantially cheaper on NAS
    /// and other network-mounted libraries. It intentionally does not discover
    /// new files or remove missing files; use the full Rescan for that.
    func rescanChanged(roots: [URL]) {
        let previous = task
        previous?.cancel()
        task = Task(priority: .utility) { [weak self] in
            await previous?.value
            guard let self, !Task.isCancelled else { return }
            let known = self.db.indexedStats(underRoots: roots.map(\.path))
            let changed = known.compactMap { item -> String? in
                guard !Task.isCancelled else { return nil }
                let values = try? URL(fileURLWithPath: item.path).resourceValues(
                    forKeys: [.fileSizeKey, .contentModificationDateKey])
                let size = Int64(values?.fileSize ?? 0)
                let mtime = Int64(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)
                return size != item.size || mtime != item.mtime ? item.path : nil
            }
            await self.runScan(roots: [], resetFailed: false, selectedPaths: changed)
        }
    }

    func cancel() {
        task?.cancel()
        // Keep the task so a successor waits for cancellation to finish.
    }

    /// Force a tag reread of the selected indexed tracks, regardless of mtime.
    func rescan(paths: [String]) {
        let previous = task
        previous?.cancel()
        task = Task(priority: .utility) { [weak self] in
            await previous?.value
            await self?.runScan(roots: [], resetFailed: false, selectedPaths: paths)
        }
    }

    // Test-only awaitable entry point.
    func scanAndWait(roots: [URL], selectedPaths: [String]? = nil) async {
        let previous = task
        previous?.cancel()
        let t = Task { [weak self] in
            await previous?.value
            await self?.runScan(roots: roots, resetFailed: false, selectedPaths: selectedPaths)
        }
        task = t
        await t.value
    }

    // MARK: - Core logic

    private func runScan(roots: [URL], resetFailed: Bool, selectedPaths: [String]? = nil) async {
        guard !Task.isCancelled else { return }

        var progress = ScanProgress(indexed: db.count(), tagged: 0, failed: 0,
                                    total: db.count(), indexing: selectedPaths == nil)
        emit(progress)
        defer {
            progress.indexed = db.count()
            progress.finished = true
            progress.cancelled = Task.isCancelled
            emit(progress)
        }
        if selectedPaths == nil {
            db.pruneRoots(keeping: roots.map { $0.path })
            let indexer = LibraryIndexer(database: db)
            if resetFailed {
                indexer.refreshRoots(roots)
                if !Task.isCancelled { db.resetFailed() }
            } else {
                indexer.indexRoots(roots)
            }
        }
        guard !Task.isCancelled else { return }
        var remaining = selectedPaths.map { Array(Set($0)).sorted() }
        let batchSize = max(maxConcurrent * 4, 20)
        progress.indexing = false
        progress.pending = remaining?.count ?? db.untaggedPaths(limit: Int.max).count
        progress.total = db.count()
        emit(progress)

        while !Task.isCancelled {
            // Reachability check between batches.
            for root in roots {
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
                    progress.interrupted = true
                    return
                }
            }

            let paths = remaining.map { Array($0.prefix(batchSize)) } ?? db.untaggedPaths(limit: batchSize)
            if remaining != nil { remaining?.removeFirst(paths.count) }
            guard !paths.isEmpty else { break }

            // Process batch with bounded concurrency.
            var batchTagged: [(path: String, tags: AudioTags)] = []
            var batchFailed: [String] = []
            var readersBusy = false

            await withTaskGroup(of: (String, TagReadOutcome<AudioTags>).self) { group in
                var inFlight = 0
                var pathIter = paths.makeIterator()

                // Seed initial tasks up to cap.
                while inFlight < maxConcurrent, let path = pathIter.next() {
                    let url = URL(fileURLWithPath: path)
                    let reader = self.tagReader
                    let timeout = self.perAssetTimeout
                    let limiter = self.readLimiter
                    group.addTask {
                        let result = await withTimeout(timeout, limiter: limiter) { await reader(url) }
                        return (path, result)
                    }
                    inFlight += 1
                }

                // Drain and refill.
                for await (path, outcome) in group {
                    switch outcome {
                    case .success(let tags):
                        batchTagged.append((path, tags))
                    case .timedOut:
                        batchFailed.append(path)
                    case .busy:
                        readersBusy = true
                    }
                    inFlight -= 1
                    if !Task.isCancelled, let path = pathIter.next() {
                        let url = URL(fileURLWithPath: path)
                        let reader = self.tagReader
                        let timeout = self.perAssetTimeout
                        let limiter = self.readLimiter
                        group.addTask {
                            let result = await withTimeout(timeout, limiter: limiter) { await reader(url) }
                            return (path, result)
                        }
                        inFlight += 1
                    }
                    if Task.isCancelled { group.cancelAll(); break }
                }
            }

            // A cancelled task must not write its trailing batch against the
            // successor scan's data.
            if Task.isCancelled { break }

            // Batch write.
            db.transaction {
                for (path, tags) in batchTagged { db.applyTags(path: path, tags: tags) }
                for path in batchFailed { db.markFailed(path: path) }
            }

            progress.tagged += batchTagged.count
            progress.failed += batchFailed.count
            progress.indexed = db.count()
            emit(progress)
            if readersBusy {
                progress.readersBusy = true
                return
            }
        }
    }
}

/// Timed-out AVFoundation reads may ignore cancellation. A slot remains held
/// until the underlying read actually exits, so repeated timeouts cannot
/// create an unbounded number of outstanding reads.
private final class TagReadLimiter: @unchecked Sendable {
    private let lock = NSLock()
    private let capacity: Int
    private var active = 0

    init(capacity: Int) { self.capacity = capacity }

    func tryAcquire() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard active < capacity else { return false }
        active += 1
        return true
    }

    func release() {
        lock.lock(); defer { lock.unlock() }
        active -= 1
    }
}

/// A single continuation can be completed by the read, deadline, or scanner
/// cancellation. Late read results are discarded; the read still releases its
/// limiter slot when it eventually exits.
private enum TagReadOutcome<T: Sendable>: Sendable {
    case success(T)
    case timedOut
    case busy
}

private final class TagReadAttempt<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<TagReadOutcome<T>, Never>?
    private var result: TagReadOutcome<T>?
    private var readTask: Task<Void, Never>?
    private var timerTask: Task<Void, Never>?

    func install(_ continuation: CheckedContinuation<TagReadOutcome<T>, Never>) {
        lock.lock()
        if let result {
            lock.unlock()
            continuation.resume(returning: result)
        } else {
            self.continuation = continuation
            lock.unlock()
        }
    }

    func setReadTask(_ task: Task<Void, Never>) {
        lock.lock()
        let finished = result != nil
        if !finished { readTask = task }
        lock.unlock()
        if finished { task.cancel() }
    }

    func setTimerTask(_ task: Task<Void, Never>) {
        lock.lock()
        let finished = result != nil
        if !finished { timerTask = task }
        lock.unlock()
        if finished { task.cancel() }
    }

    func finish(_ value: TagReadOutcome<T>, cancelRead: Bool = false) {
        lock.lock()
        guard result == nil else { lock.unlock(); return }
        result = value
        let continuation = self.continuation
        self.continuation = nil
        let read = cancelRead ? readTask : nil
        let timer = timerTask
        readTask = nil
        timerTask = nil
        lock.unlock()
        timer?.cancel()
        read?.cancel()
        continuation?.resume(returning: value)
    }
}

private func withTimeout<T: Sendable>(_ seconds: TimeInterval, limiter: TagReadLimiter,
                                      _ op: @escaping @Sendable () async -> T) async -> TagReadOutcome<T> {
    guard !Task.isCancelled else { return .timedOut }
    guard limiter.tryAcquire() else { return .busy }
    let attempt = TagReadAttempt<T>()
    return await withTaskCancellationHandler {
        await withCheckedContinuation { continuation in
            attempt.install(continuation)
            let read = Task.detached(priority: .utility) {
                guard !Task.isCancelled else {
                    limiter.release()
                    attempt.finish(.timedOut)
                    return
                }
                let value = await op()
                limiter.release()
                attempt.finish(.success(value))
            }
            attempt.setReadTask(read)
            let timer = Task.detached(priority: .utility) {
                do { try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000)) }
                catch { return }
                attempt.finish(.timedOut, cancelRead: true)
            }
            attempt.setTimerTask(timer)
        }
    } onCancel: {
        attempt.finish(.timedOut, cancelRead: true)
    }
}
