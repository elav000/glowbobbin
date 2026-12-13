import XCTest
@testable import GlowBobbin

final class AudioTagReaderTests: XCTestCase {
    func testMissingFileYieldsEmptyTags() async {
        let url = URL(fileURLWithPath: NSTemporaryDirectory() + "nope-\(UUID().uuidString).mp3")
        let tags = await AudioTagReader.live(url)
        XCTAssertNil(tags.artist)
        XCTAssertNil(tags.title)
        XCTAssertNil(tags.album)
    }
}
