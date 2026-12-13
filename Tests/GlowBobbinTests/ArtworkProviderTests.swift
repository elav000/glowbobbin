import XCTest
import ImageIO
@testable import GlowBobbin

final class ArtworkProviderTests: XCTestCase {
    private var tmp: URL!

    override func setUp() {
        super.setUp()
        tmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("art-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDown() {
        try? FileManager.default.removeItem(at: tmp)
        super.tearDown()
    }

    private func touch(_ name: String) {
        FileManager.default.createFile(atPath: tmp.appendingPathComponent(name).path, contents: Data())
    }

    /// Headless-safe PNG (CGContext + ImageIO, per AGENTS.md — no lockFocus).
    @discardableResult
    private func writePNG(_ name: String) -> URL {
        let url = tmp.appendingPathComponent(name)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let cg = ctx.makeImage()!
        let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, cg, nil)
        CGImageDestinationFinalize(dest)
        return url
    }

    private func row(_ file: String) -> LibraryRow {
        LibraryRow(path: tmp.appendingPathComponent(file).path, root: tmp.path, filename: file,
                   artist: nil, albumArtist: nil, album: nil, title: file, trackNo: nil, discNo: nil,
                   year: nil, genre: nil, duration: nil, size: 1, mtime: 1, tagsRead: 1)
    }

    func testResolverProvidesLoadedArtworkSynchronouslyForRebuiltViews() async throws {
        writePNG("cover.png")
        let track = row("song.mp3")
        let provider = ArtworkProvider()
        let resolver = LibraryArtworkResolver(local: provider)
        XCTAssertNil(resolver.cachedThumbnail(for: track, maxPixel: 400))
        let loaded = await resolver.thumbnail(for: track, maxPixel: 400)
        let image = try XCTUnwrap(loaded)
        XCTAssertTrue(resolver.cachedThumbnail(for: track, maxPixel: 400) === image)
        provider.invalidate(row: track)
        XCTAssertNil(resolver.cachedThumbnail(for: track, maxPixel: 400))
    }

    func testRemoteArtworkIdentityUsesAlbumSourceTagAndSize() {
        let sourceID = UUID()
        var first = row("one.mp3")
        first.remoteReference = .jellyfin(sourceID: sourceID, itemID: "one")
        first.albumItemID = "album"
        first.albumImageTag = "tag-a"
        var second = first
        second.remoteReference = .jellyfin(sourceID: sourceID, itemID: "two")
        let key = LibraryArtworkResolver.cacheKey(for: first, maxPixel: 400)
        XCTAssertEqual(key, LibraryArtworkResolver.cacheKey(for: second, maxPixel: 400))
        second.albumImageTag = "tag-b"
        XCTAssertNotEqual(key, LibraryArtworkResolver.cacheKey(for: second, maxPixel: 400))
        second = first
        second.remoteReference = .jellyfin(sourceID: UUID(), itemID: "one")
        XCTAssertNotEqual(key, LibraryArtworkResolver.cacheKey(for: second, maxPixel: 400))
        XCTAssertNotEqual(key, LibraryArtworkResolver.cacheKey(for: first, maxPixel: 128))
    }

    // MARK: folderImageURL (pure)

    func testFolderImagePrefersCoverThenFolderThenFront() {
        touch("front.jpg"); touch("folder.jpg"); touch("cover.jpg")
        XCTAssertEqual(ArtworkProvider.folderImageURL(in: tmp)?.lastPathComponent, "cover.jpg")
    }
    func testFolderImageIsCaseInsensitive() {
        touch("Folder.JPG")
        XCTAssertEqual(ArtworkProvider.folderImageURL(in: tmp)?.lastPathComponent, "Folder.JPG")
    }
    func testFolderImageNilWhenNoCover() {
        touch("notes.txt"); touch("track.mp3")
        XCTAssertNil(ArtworkProvider.folderImageURL(in: tmp))
    }
    func testFolderImageFallsBackToFirstLooseImage() {
        // No cover/folder/front, but a "00-<album>.jpg" cover that sorts first.
        touch("00-anastasia-1997.jpg"); touch("booklet-02.jpg"); touch("track.mp3")
        XCTAssertEqual(ArtworkProvider.folderImageURL(in: tmp)?.lastPathComponent, "00-anastasia-1997.jpg")
    }
    func testNamedCoverBeatsLooseImage() {
        touch("00-album.jpg"); touch("cover.jpg")
        XCTAssertEqual(ArtworkProvider.folderImageURL(in: tmp)?.lastPathComponent, "cover.jpg")
    }

    // MARK: thumbnail loading

    func testEmbeddedArtworkPathReturnsThumbnail() async {
        let pngData = try! Data(contentsOf: writePNG("embedded.png"))
        let provider = ArtworkProvider(embeddedReader: { _ in pngData })
        let img = await provider.thumbnail(for: row("song.mp3"), maxPixel: 56)
        XCTAssertNotNil(img)
    }

    func testFolderFallbackWhenNoEmbedded() async {
        writePNG("cover.png")
        let provider = ArtworkProvider(embeddedReader: { _ in nil })  // no embedded art
        let img = await provider.thumbnail(for: row("song.mp3"), maxPixel: 56)
        XCTAssertNotNil(img)
    }

    func testFolderCoverSkipsEmbeddedReaderAcrossAlbum() async {
        writePNG("cover.png")
        let provider = ArtworkProvider(embeddedReader: { _ in
            XCTFail("A shared folder cover should avoid reading embedded art")
            return nil
        })
        let first = await provider.thumbnail(for: row("a.flac"), maxPixel: 56)
        let second = await provider.thumbnail(for: row("b.flac"), maxPixel: 56)
        XCTAssertNotNil(first)
        XCTAssertTrue(first === second)
    }

    func testFolderImageDecodedOnceAndSharedAcrossTracks() async {
        writePNG("cover.png")
        let provider = ArtworkProvider(embeddedReader: { _ in nil })
        let a = await provider.thumbnail(for: row("a.mp3"), maxPixel: 56)
        let b = await provider.thumbnail(for: row("b.mp3"), maxPixel: 56)
        // Same directory ⇒ the folder image is cached and shared (same instance).
        XCTAssertNotNil(a)
        XCTAssertTrue(a === b)
    }

    func testNoArtReturnsNil() async {
        let provider = ArtworkProvider(embeddedReader: { _ in nil })
        let img = await provider.thumbnail(for: row("song.mp3"), maxPixel: 56)
        XCTAssertNil(img)
    }
    // Native FLAC fixtures keep artwork inside metadata, with no folder cover.
    private func be32(_ value: Int) -> Data {
        Data((0..<4).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) })
    }

    private func picture(_ image: Data, type: Int = 3, mime: String = "image/png") -> Data {
        var block = be32(type)
        block.append(be32(mime.utf8.count))
        block.append(Data(mime.utf8))
        for value in [0, 8, 8, 32, 0, image.count] { block.append(be32(value)) }
        block.append(image)
        return block
    }

    private func flac(_ blocks: [(UInt8, Data)]) -> Data {
        var data = Data("fLaC".utf8)
        let blocks = [(UInt8(0), Data(repeating: 0, count: 34))] + blocks
        for (index, block) in blocks.enumerated() {
            data.append(block.0 | (index == blocks.count - 1 ? 0x80 : 0))
            data.append(contentsOf: be32(block.1.count).suffix(3))
            data.append(block.1)
        }
        return data
    }

    private func embeddedPNG() throws -> Data {
        let url = writePNG("temporary.png")
        let data = try Data(contentsOf: url)
        try FileManager.default.removeItem(at: url)
        return data
    }

    func testLiveFLACReaderAndThumbnailWithoutFolderArtwork() async throws {
        let png = try embeddedPNG()
        let url = tmp.appendingPathComponent("song.FLAC")
        try flac([(4, Data(repeating: 0, count: 8)), (6, picture(png))]).write(to: url)
        let embedded = await ArtworkProvider.liveEmbeddedReader(url)
        XCTAssertEqual(embedded, png)
        XCTAssertNil(ArtworkProvider.folderImageURL(in: tmp))
        let thumbnail = await ArtworkProvider().thumbnail(for: row("song.FLAC"), maxPixel: 56)
        XCTAssertNotNil(thumbnail)
    }

    func testFLACPrefersFrontCoverAndSkipsLinkedAndInvalidImages() throws {
        let png = try embeddedPNG()
        // A second valid PNG payload with different trailing bytes distinguishes selection.
        let back = png + Data([0])
        let url = tmp.appendingPathComponent("song.flac")
        try flac([(6, picture(back, type: 4)),
                  (6, picture(Data("https://example.com/art".utf8), mime: "-->")),
                  (6, picture(Data([1, 2, 3]))),
                  (6, picture(png))]).write(to: url)
        XCTAssertEqual(FLACArtworkReader.read(from: url), png)
        try flac([(6, picture(back, type: 4))]).write(to: url)
        XCTAssertEqual(FLACArtworkReader.read(from: url), back)
    }

    func testFLACRejectsTruncatedAndOverflowingPictureLengths() throws {
        let png = try embeddedPNG()
        let url = tmp.appendingPathComponent("song.flac")
        let valid = flac([(6, picture(png))])
        for length in 0..<valid.count {
            try valid.prefix(length).write(to: url)
            XCTAssertNil(FLACArtworkReader.read(from: url), "Truncated at \(length)")
        }
        try flac([(6, be32(3) + be32(0xffffffff))]).write(to: url)
        XCTAssertNil(FLACArtworkReader.read(from: url))
    }

    func testFLACStopsBeforeAudioAndHandlesMissingArt() throws {
        let url = tmp.appendingPathComponent("song.flac")
        let png = try embeddedPNG()
        // A picture-like byte sequence after the last metadata block is audio, not art.
        try (flac([]) + flac([(6, picture(png))])).write(to: url)
        XCTAssertNil(FLACArtworkReader.read(from: url))
        XCTAssertNil(FLACArtworkReader.read(from: tmp.appendingPathComponent("missing.flac")))
    }

    func testEmbeddedExtractionPreservesPNGAndExistingCover() throws {
        let png = try embeddedPNG()
        XCTAssertTrue(ArtworkProvider.writeEmbeddedCover(png, to: tmp))
        XCTAssertEqual(try Data(contentsOf: tmp.appendingPathComponent("cover.png")), png)
        XCTAssertFalse(ArtworkProvider.writeEmbeddedCover(png + Data([0]), to: tmp))
        XCTAssertEqual(try Data(contentsOf: tmp.appendingPathComponent("cover.png")), png)
    }

    func testEmbeddedExtractionSettingAndFolderReuse() async throws {
        let original = LibrarySettingsStore.defaults
        let suite = "art-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        LibrarySettingsStore.defaults = defaults
        defer {
            LibrarySettingsStore.defaults = original
            defaults.removePersistentDomain(forName: suite)
        }
        let png = try embeddedPNG()
        XCTAssertFalse(LibrarySettingsStore.saveEmbeddedArtworkToFolder)
        let disabled = ArtworkProvider(embeddedReader: { _ in png })
        _ = await disabled.thumbnail(for: row("a.flac"), maxPixel: 56)
        XCTAssertNil(ArtworkProvider.folderImageURL(in: tmp))
        LibrarySettingsStore.saveEmbeddedArtworkToFolder = true
        let enabled = ArtworkProvider(embeddedReader: { url in
            XCTAssertEqual(url.lastPathComponent, "a.flac")
            return png
        })
        let a = await enabled.thumbnail(for: row("a.flac"), maxPixel: 56)
        let b = await enabled.thumbnail(for: row("b.flac"), maxPixel: 56)
        XCTAssertNotNil(a)
        XCTAssertTrue(a === b)
        XCTAssertEqual(try Data(contentsOf: tmp.appendingPathComponent("cover.png")), png)
    }

}
