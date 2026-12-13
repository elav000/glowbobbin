// Tests/GlowBobbinTests/LibraryIndexerTests.swift
import XCTest
@testable import GlowBobbin

final class LibraryIndexerTests: XCTestCase {
    private var dbPath: String!
    private var db: LibraryDatabase!
    private var tmp: URL!

    override func setUp() {
        super.setUp()
        dbPath = NSTemporaryDirectory() + "idx-\(UUID().uuidString).sqlite"
        db = LibraryDatabase(path: dbPath)
        tmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("idxroot-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDown() {
        db = nil
        for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: dbPath + s) }
        try? FileManager.default.removeItem(at: tmp)
        super.tearDown()
    }

    private func writeFile(_ name: String, bytes: String = "x") -> URL {
        let url = tmp.appendingPathComponent(name)
        try? bytes.data(using: .utf8)!.write(to: url)
        return url
    }

    func testFastPassIndexesAudioFilesOnly() {
        _ = writeFile("a.mp3"); _ = writeFile("b.flac"); _ = writeFile("notes.txt")
        LibraryIndexer(database: db).indexRoots([tmp])
        XCTAssertEqual(db.count(), 2)
        XCTAssertEqual(db.search("a", limit: 10).first?.filename, "a.mp3")
    }

    func testEnrichmentSurvivesUnchangedReindex() {
        let a = writeFile("a.mp3")
        let indexer = LibraryIndexer(database: db)
        indexer.indexRoots([tmp])
        db.applyTags(path: a.path, artist: "Real", title: "Song", album: nil, duration: 200)
        indexer.indexRoots([tmp])                       // unchanged -> must NOT clobber
        XCTAssertEqual(db.search("real", limit: 10).first?.artist, "Real")
        XCTAssertEqual(db.stat(path: a.path) != nil, true)
    }

    func testRefreshDeletesMissingUnderReachableRoot() {
        let a = writeFile("a.mp3"); _ = writeFile("b.mp3")
        let indexer = LibraryIndexer(database: db)
        indexer.indexRoots([tmp])
        XCTAssertEqual(db.count(), 2)
        try? FileManager.default.removeItem(at: a)
        indexer.refreshRoots([tmp])
        XCTAssertEqual(db.count(), 1)                   // a.mp3 pruned
    }

    func testUnreachableActualRootDeletesNothing() {
        _ = writeFile("a.mp3"); _ = writeFile("b.mp3")
        let indexer = LibraryIndexer(database: db)
        indexer.indexRoots([tmp])
        XCTAssertEqual(db.count(), 2)
        // The drive backing the REAL indexed root goes away (unmount/absent):
        try? FileManager.default.removeItem(at: tmp)
        indexer.refreshRoots([tmp])
        XCTAssertEqual(db.count(), 2)   // reachability gate must preserve all rows
    }

    func testUnreachableRootDeletesNothing() {
        _ = writeFile("a.mp3"); _ = writeFile("b.mp3")
        let indexer = LibraryIndexer(database: db)
        indexer.indexRoots([tmp])
        let missingRoot = URL(fileURLWithPath: "/Volumes/definitely-not-mounted-\(UUID().uuidString)")
        // Refresh with the real root replaced by an unreachable one:
        indexer.refreshRoots([missingRoot])
        XCTAssertEqual(db.count(), 2)                   // nothing pruned
    }
}
