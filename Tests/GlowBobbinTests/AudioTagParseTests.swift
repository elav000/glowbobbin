import XCTest
@testable import GlowBobbin

final class AudioTagParseTests: XCTestCase {
    func testLeadingInt() {
        XCTAssertEqual(AudioTagParse.leadingInt("3/12"), 3)
        XCTAssertEqual(AudioTagParse.leadingInt("07"), 7)
        XCTAssertEqual(AudioTagParse.leadingInt("  5 "), 5)
        XCTAssertNil(AudioTagParse.leadingInt(""))
        XCTAssertNil(AudioTagParse.leadingInt("none"))
    }
    func testYear() {
        XCTAssertEqual(AudioTagParse.year(from: "1997"), 1997)
        XCTAssertEqual(AudioTagParse.year(from: "1997-08-01T00:00:00Z"), 1997)
        XCTAssertNil(AudioTagParse.year(from: "nope"))
    }
    func testMissingFileYieldsEmptyTags() async {
        let url = URL(fileURLWithPath: NSTemporaryDirectory() + "no-\(UUID().uuidString).mp3")
        let t = await AudioTagReader.live(url)
        XCTAssertNil(t.artist); XCTAssertNil(t.trackNo); XCTAssertNil(t.year)
    }
}
