import XCTest
@testable import GlowBobbin

final class WAVTagReaderTests: XCTestCase {
    private func be32(_ value: Int) -> Data {
        Data((0..<4).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) })
    }

    private func syncSafe32(_ value: Int) -> Data {
        Data([UInt8((value >> 21) & 0x7f), UInt8((value >> 14) & 0x7f),
              UInt8((value >> 7) & 0x7f), UInt8(value & 0x7f)])
    }

    private func textFrame(_ id: String, _ value: String) -> Data {
        let payload = Data([1, 0xff, 0xfe]) + value.data(using: .utf16LittleEndian)! + Data([0, 0])
        return Data(id.utf8) + be32(payload.count) + Data([0, 0]) + payload
    }

    private func apicFrame(_ image: Data) -> Data {
        let payload = Data([3]) + Data("image/jpeg".utf8) + Data([0, 3]) + Data("cover".utf8) + Data([0]) + image
        return Data("APIC".utf8) + be32(payload.count) + Data([0, 0]) + payload
    }

    private func wav(_ frames: Data) -> Data {
        let frameSize = frames.count
        let id3 = Data("ID3".utf8) + Data([3, 0, 0]) + syncSafe32(frameSize) + frames
        let listData = Data("INFOIART\u{04}\u{00}\u{00}\u{00}Test\0".utf8)
        var chunks = Data("fmt ".utf8)
        chunks.append(Data([16, 0, 0, 0]))
        chunks.append(Data(repeating: 0, count: 16))
        chunks.append(Data("data".utf8))
        chunks.append(be32(1024).reversedData)
        chunks.append(Data(repeating: 0, count: 1024))
        chunks.append(Data("LIST".utf8))
        chunks.append(be32(listData.count).reversedData)
        chunks.append(listData)
        if listData.count & 1 != 0 { chunks.append(0) }
        chunks.append(Data("id3 ".utf8))
        chunks.append(be32(id3.count).reversedData)
        chunks.append(id3)
        return Data("RIFF".utf8) + be32(chunks.count + 4).reversedData + Data("WAVE".utf8) + chunks
    }

    func testReadsMp3tagStyleID3AndAPICFromWAV() throws {
        let image = Data([0xff, 0xd8, 0xff, 0xd9])
        let data = wav(textFrame("TIT2", "Rock N' Roll") + textFrame("TPE1", "Skrillex")
                       + textFrame("TALB", "Scary Monsters") + textFrame("TPE2", "Skrillex")
                       + textFrame("TRCK", "1") + textFrame("TPOS", "2")
                       + textFrame("TYER", "2010") + apicFrame(image))
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("wav-\(UUID()).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try data.write(to: url)
        let result = WAVTagReader.read(from: url)
        XCTAssertEqual(result?.tags.title, "Rock N' Roll")
        XCTAssertEqual(result?.tags.artist, "Skrillex")
        XCTAssertEqual(result?.tags.album, "Scary Monsters")
        XCTAssertEqual(result?.tags.albumArtist, "Skrillex")
        XCTAssertEqual(result?.tags.trackNo, 1)
        XCTAssertEqual(result?.tags.discNo, 2)
        XCTAssertEqual(result?.tags.year, 2010)
        XCTAssertEqual(result?.artwork, image)
    }

    func testReadsTaggedNASWAVWhenProvided() async throws {
        guard let path = ProcessInfo.processInfo.environment["GLOWBOBBIN_WAV_TAG_SAMPLE"] else {
            throw XCTSkip("Set GLOWBOBBIN_WAV_TAG_SAMPLE to a tagged WAV file")
        }
        let url = URL(fileURLWithPath: path)
        let native = try XCTUnwrap(WAVTagReader.read(from: url))
        XCTAssertEqual(native.tags.title, "The Emergency (Radio Edit)")
        XCTAssertEqual(native.tags.artist, "BT & Andrew Bayer")
        XCTAssertEqual(native.tags.album, "The Emergency")
        XCTAssertEqual(native.tags.albumArtist, "BT & Andrew Bayer")
        XCTAssertEqual(native.tags.trackNo, 1)
        XCTAssertEqual(native.tags.discNo, 1)

        let merged = await AudioTagReader.live(url)
        XCTAssertEqual(merged.title, native.tags.title)
        XCTAssertEqual(merged.albumArtist, native.tags.albumArtist)
    }

    func testFolderRescanQueryDoesNotRequireWholeLibraryBrowse() {
        let path = NSTemporaryDirectory() + "wav-folder-\(UUID()).sqlite"
        defer { for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) } }
        let db = LibraryDatabase(path: path)!
        db.upsert(LibraryRow(path: "/music/a/one.wav", root: "/music", filename: "one.wav",
                             title: "One", size: 1, mtime: 1, tagsRead: 1))
        db.upsert(LibraryRow(path: "/music/b/two.wav", root: "/music", filename: "two.wav",
                             title: "Two", size: 1, mtime: 1, tagsRead: 1))
        XCTAssertEqual(db.rows(inDirectory: "/music/a").map(\.filename), ["one.wav"])
    }
}

private extension Data {
    var reversedData: Data { Data(reversed()) }
}
