import XCTest
import SQLite3
@testable import GlowBobbin

final class FLACTagReaderTests: XCTestCase {
    private func le32(_ value: Int) -> Data {
        Data((0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) })
    }

    private func comments(_ entries: [String]) -> Data {
        var data = le32(3) + Data("XLD".utf8) + le32(entries.count)
        for entry in entries {
            data.append(le32(entry.utf8.count))
            data.append(Data(entry.utf8))
        }
        return data
    }

    private func flac(_ entries: [String]) -> Data {
        let block = comments(entries)
        var data = Data("fLaC".utf8)
        data.append(contentsOf: [0, 0, 0, 34])
        data.append(Data(repeating: 0, count: 34))
        data.append(contentsOf: [0x84, UInt8(truncatingIfNeeded: block.count >> 16),
                                UInt8(truncatingIfNeeded: block.count >> 8), UInt8(truncatingIfNeeded: block.count)])
        data.append(block)
        return data
    }

    func testXLDCommentsAndExtendedFields() {
        let tags = FLACTagReader.parse(comments([
            "TITLE=Until The Sunrise", "ARTIST=Timeflies", "ALBUM=The Scotch Tape",
            "GENRE=Rap", "TRACKNUMBER=11", "DISCNUMBER=1", "DATE=2011",
            "ALBUMARTIST=Timeflies", "BPM=125.5", "INITIALKEY=Am"
        ]))
        XCTAssertEqual(tags?.title, "Until The Sunrise")
        XCTAssertEqual(tags?.artist, "Timeflies")
        XCTAssertEqual(tags?.album, "The Scotch Tape")
        XCTAssertEqual(tags?.genre, "Rap")
        XCTAssertEqual(tags?.trackNo, 11)
        XCTAssertEqual(tags?.discNo, 1)
        XCTAssertEqual(tags?.year, 2011)
        XCTAssertEqual(tags?.albumArtist, "Timeflies")
        XCTAssertEqual(tags?.bpm, 125.5)
        XCTAssertEqual(tags?.key, "Am")
    }

    func testUnicodeEmptyRepeatedTagsAndAliases() {
        let tags = FLACTagReader.parse(comments([
            "title= ", "title=夜 = Nuit", "artist=Björk", "ARTIST=Second",
            "tracknumber=03/12", "discnumber=2/3", "date=2024-01-02",
            "album artist=Various Artists", "tempo=NaN", "BPM=120", "KEY=Dm",
            "UNKNOWN=Ignored", "MISSING_EQUALS"
        ]))
        XCTAssertEqual(tags?.title, "夜 = Nuit")
        XCTAssertEqual(tags?.artist, "Björk")
        XCTAssertEqual(tags?.trackNo, 3)
        XCTAssertEqual(tags?.discNo, 2)
        XCTAssertEqual(tags?.year, 2024)
        XCTAssertEqual(tags?.albumArtist, "Various Artists")
        XCTAssertEqual(tags?.bpm, 120)
        XCTAssertEqual(tags?.key, "Dm")
    }

    func testMalformedLengthsAndTruncation() {
        let block = comments(["TITLE=Hello"])
        for length in 0..<block.count {
            XCTAssertNil(FLACTagReader.parse(Data(block.prefix(length))))
        }
        XCTAssertNil(FLACTagReader.parse(le32(0xffffffff)))
        XCTAssertNil(FLACTagReader.parse(le32(0) + le32(0xffffffff)))
        XCTAssertNil(FLACTagReader.parse(le32(0) + le32(1) + le32(0xffffffff)))
    }

    func testLibraryAndPlaylistReadNativeFLACComments() async throws {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("tags-\(UUID()).FLAC")
        defer { try? FileManager.default.removeItem(at: url) }
        try flac(["TITLE=Until The Sunrise", "ARTIST=Timeflies", "ALBUM=The Scotch Tape"]).write(to: url)
        let tags = await AudioTagReader.live(url)
        XCTAssertEqual(tags.title, "Until The Sunrise")
        XCTAssertEqual(tags.artist, "Timeflies")
        XCTAssertEqual(tags.album, "The Scotch Tape")
        let info = await MetadataLoader.read(url)
        XCTAssertEqual(info.title, tags.title)
        XCTAssertEqual(info.artist, tags.artist)
    }

    func testMergeKeepsTechnicalFieldsAndFallbackTags() {
        var tags = AudioTags(artist: "Fallback", title: "Old", duration: 42, sampleRate: 44100, codec: "FLAC")
        FLACTagReader.merge(AudioTags(title: "New"), into: &tags)
        XCTAssertEqual(tags.title, "New")
        XCTAssertEqual(tags.artist, "Fallback")
        XCTAssertEqual(tags.duration, 42)
        XCTAssertEqual(tags.sampleRate, 44100)
        XCTAssertEqual(tags.codec, "FLAC")
    }

    func testV4BackfillOnlyResetsFLACOnce() {
        let path = NSTemporaryDirectory() + "flac-migration-\(UUID()).sqlite"
        defer { for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) } }
        do {
            let db = LibraryDatabase(path: path)!
            for name in ["a.FLAC", "b.mp3"] {
                db.upsert(LibraryRow(path: "/music/" + name, root: "/music", filename: name,
                                     artist: "Keep", title: "Keep", size: 1, mtime: 1, tagsRead: 1))
            }
        }
        var conn: OpaquePointer?
        sqlite3_open(path, &conn)
        sqlite3_exec(conn, "PRAGMA user_version=3", nil, nil, nil)
        sqlite3_close(conn)
        do {
            let db = LibraryDatabase(path: path)!
            XCTAssertEqual(db.untaggedPaths(limit: 10), ["/music/a.FLAC"])
            XCTAssertEqual(db.browse(sort: .title, ascending: true, filter: nil, limit: 0).first?.title, "Keep")
            db.applyTags(path: "/music/a.FLAC", tags: AudioTags(title: "Correct"))
        }
        let db = LibraryDatabase(path: path)!
        XCTAssertTrue(db.untaggedPaths(limit: 10).isEmpty)
    }
}
