// Tests/GlowBobbinTests/LibraryScannerTests.swift
import XCTest
@testable import GlowBobbin

final class LibraryScannerTests: XCTestCase {
    private var dbPath: String!
    private var db: LibraryDatabase!
    private var tmp: URL!

    override func setUp() {
        super.setUp()
        dbPath = NSTemporaryDirectory() + "scan-\(UUID().uuidString).sqlite"
        db = LibraryDatabase(path: dbPath)
        tmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("scanroot-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDown() {
        db = nil
        for s in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: dbPath + s)
        }
        try? FileManager.default.removeItem(at: tmp)
        super.tearDown()
    }

    private func write(_ n: String) {
        try? "x".data(using: .utf8)!.write(to: tmp.appendingPathComponent(n))
    }

    func testScanTagsAllRows() async {
        write("a.mp3"); write("b.mp3")
        let reader: TagReader = { url in AudioTags(artist: "Art", title: url.lastPathComponent) }
        let scanner = LibraryScanner(database: db, tagReader: reader, maxConcurrent: 2, perAssetTimeout: 5)
        await scanner.scanAndWait(roots: [tmp])
        XCTAssertEqual(db.count(), 2)
        XCTAssertTrue(db.untaggedPaths(limit: 10).isEmpty)
        XCTAssertEqual(db.browse(sort: .artist, ascending: true, filter: nil, limit: 10).first?.artist, "Art")
    }

    func testFailingReaderMarksFailedAndResumeSkips() async {        write("bad.mp3")
        let scanner = LibraryScanner(database: db, tagReader: { _ in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            return AudioTags()
        }, maxConcurrent: 1, perAssetTimeout: 1)
        let start = Date()
        await scanner.scanAndWait(roots: [tmp])
        let elapsed = Date().timeIntervalSince(start)
        // Row is marked failed (-1), so untaggedPaths (tags_read=0) returns empty:
        XCTAssertTrue(db.untaggedPaths(limit: 10).isEmpty)
        // Should finish well under 10s (timeout fired at 1s):
        XCTAssertLessThan(elapsed, 5.0)
    }

    func testTimeoutDoesNotWaitForReaderThatIgnoresCancellation() async {
        write("stalled.mp3")
        let starts = LockedCount()
        let scanner = LibraryScanner(database: db, tagReader: { _ in
            starts.increment()
            return await withCheckedContinuation { continuation in
                // Deliberately does not observe Task cancellation, as can
                // happen while AVFoundation waits on a network share.
                DispatchQueue.global().asyncAfter(deadline: .now() + 1.0) {
                    continuation.resume(returning: AudioTags(artist: "Too late"))
                }
            }
        }, maxConcurrent: 1, perAssetTimeout: 0.1)

        let start = Date()
        await scanner.scanAndWait(roots: [tmp])
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.7)
        XCTAssertEqual(db.browse(sort: .title, ascending: true, filter: nil, limit: 0).first?.tagsRead, -1)

        // The unresolved reader keeps its slot. A second scan must neither
        // wait for it nor launch another outstanding metadata read.
        await scanner.scanAndWait(roots: [tmp], selectedPaths: [tmp.appendingPathComponent("stalled.mp3").path])
        XCTAssertEqual(starts.value, 1)
        XCTAssertNil(db.browse(sort: .title, ascending: true, filter: nil, limit: 0).first?.artist)

        write("pending.mp3")
        await scanner.scanAndWait(roots: [tmp])
        XCTAssertEqual(starts.value, 1)
        XCTAssertEqual(db.browse(sort: .title, ascending: true, filter: nil, limit: 0)
            .first { $0.filename == "pending.mp3" }?.tagsRead, 0)
        XCTAssertEqual(scanner.lastProgress?.readersBusy, true)

        try? await Task.sleep(nanoseconds: 1_050_000_000)
        XCTAssertNil(db.browse(sort: .title, ascending: true, filter: nil, limit: 0)
            .first { $0.filename == "stalled.mp3" }?.artist)
    }

    // A rescan of an already-tagged library never hits `tagged+failed >= total`
    // (no untagged rows to process), yet the scanner must still emit a TERMINAL
    // ScanProgress with finished == true so the browser stops its reload Timer.
    func testRescanOfAlreadyTaggedLibraryEmitsFinished() async {
        write("a.mp3"); write("b.mp3")
        let reader: TagReader = { url in AudioTags(artist: "Art", title: url.lastPathComponent) }
        let scanner = LibraryScanner(database: db, tagReader: reader, maxConcurrent: 2, perAssetTimeout: 5)

        // First pass tags everything.
        await scanner.scanAndWait(roots: [tmp])
        XCTAssertTrue(db.untaggedPaths(limit: 10).isEmpty)
        XCTAssertEqual(db.count(), 2)

        // Second pass (a rescan): unchanged files keep tags_read=1, so `tagged`
        // stays 0 while `total` == 2. Capture progress and assert a finished
        // terminal fires anyway.
        let box = ProgressBox()
        scanner.onProgress = { box.record($0) }
        await scanner.scanAndWait(roots: [tmp])

        let all = box.all
        XCTAssertTrue(all.contains { $0.finished },
                      "expected a terminal finished=true progress on rescan")
        XCTAssertEqual(all.last?.finished, true, "terminal progress must be last")
        // Proves completion fired even though tagged+failed (0) < total (2).
        if let terminal = all.last {
            XCTAssertLessThan(terminal.tagged + terminal.failed, terminal.total)
        }
    }
    func testProgressStartsBeforeIndexingAndCountsPendingTags() async {
        write("a.flac")
        let scanner = LibraryScanner(database: db, tagReader: { _ in AudioTags(title: "Tagged") })
        let box = ProgressBox()
        scanner.onProgress = { box.record($0) }
        await scanner.scanAndWait(roots: [tmp])
        XCTAssertEqual(box.all.first?.indexing, true)
        XCTAssertTrue(box.all.contains { !$0.indexing && !$0.finished && $0.pending == 1 })
        XCTAssertEqual(box.all.last?.statusText, "Scan complete — 1 tagged, 0 failed · 1 tracks")
    }

    func testCancellationDuringIndexingEmitsCancelledTerminal() async {
        write("a.flac")
        let scanner = LibraryScanner(database: db, tagReader: { _ in AudioTags() })
        let box = ProgressBox()
        scanner.onProgress = { progress in
            box.record(progress)
            if progress.indexing && !progress.finished { scanner.cancel() }
        }
        await scanner.scanAndWait(roots: [tmp])
        XCTAssertEqual(box.all.last?.finished, true)
        XCTAssertEqual(box.all.last?.cancelled, true)
        XCTAssertEqual(db.count(), 0)
        scanner.onProgress = nil
    }

    func testCancelledTagPassLeavesPendingRowsForNextScan() async {
        write("a.flac"); write("b.flac")
        let scanner = LibraryScanner(database: db, tagReader: { _ in AudioTags(artist: "Read") })
        scanner.onProgress = { p in
            if !p.indexing && !p.finished { scanner.cancel() }
        }
        await scanner.scanAndWait(roots: [tmp])
        XCTAssertEqual(db.untaggedPaths(limit: 10).count, 2)
        scanner.onProgress = nil
        await scanner.scanAndWait(roots: [tmp])
        XCTAssertTrue(db.untaggedPaths(limit: 10).isEmpty)
    }

    func testTargetedRescanRereadsOnlySelectedAlreadyTaggedTrack() async {
        write("a.flac"); write("b.flac")
        let initial = LibraryScanner(database: db, tagReader: { _ in AudioTags(artist: "Old") })
        await initial.scanAndWait(roots: [tmp])
        let scanner = LibraryScanner(database: db, tagReader: { _ in AudioTags(artist: "New") })
        await scanner.scanAndWait(roots: [], selectedPaths: [tmp.appendingPathComponent("a.flac").path])
        let rows = db.browse(sort: .title, ascending: true, filter: nil, limit: 0)
        XCTAssertEqual(rows.first { $0.filename == "a.flac" }?.artist, "New")
        XCTAssertEqual(rows.first { $0.filename == "b.flac" }?.artist, "Old")
        XCTAssertEqual(rows.count, 2)
    }

}

// Thread-safe collector for ScanProgress emissions (onProgress fires off the
// scanner's Task executor).
private final class ProgressBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [ScanProgress] = []
    func record(_ p: ScanProgress) { lock.lock(); storage.append(p); lock.unlock() }
    var all: [ScanProgress] { lock.lock(); defer { lock.unlock() }; return storage }
}

private final class LockedCount: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func increment() { lock.lock(); count += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
}
