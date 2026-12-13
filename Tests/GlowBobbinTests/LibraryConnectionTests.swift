// Tests/GlowBobbinTests/LibraryConnectionTests.swift
import XCTest
@testable import GlowBobbin

final class LibraryConnectionTests: XCTestCase {
    private var dbPath: String!
    private var db: LibraryDatabase!
    override func setUp() {
        super.setUp()
        dbPath = NSTemporaryDirectory() + "conn-\(UUID().uuidString).sqlite"
        db = LibraryDatabase(path: dbPath)
    }
    override func tearDown() {
        db = nil
        for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: dbPath + s) }
        super.tearDown()
    }
    private func row(_ p: String) -> LibraryRow {
        LibraryRow(path: p, root: "/r", filename: "f.mp3", artist: nil, albumArtist: nil,
                   album: nil, title: "f", trackNo: nil, discNo: nil, year: nil, genre: nil,
                   duration: nil, size: 1, mtime: 1, tagsRead: 0)
    }
    func testTransactionCommitsBatch() {
        db.transaction {
            for i in 0..<50 { db.upsert(row("/r/\(i).mp3")) }
        }
        XCTAssertEqual(db.count(), 50)
    }
    func testReadsUseSeparateConnection() {
        db.upsert(row("/r/a.mp3"))
        XCTAssertEqual(db.count(), 1)
        XCTAssertEqual(db.search("a", limit: 10).count, 1)
    }
}
