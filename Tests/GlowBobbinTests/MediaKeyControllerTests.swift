import XCTest
@testable import GlowBobbin

final class MediaKeyControllerTests: XCTestCase {
    func testFunctionKeysMapToExpectedTransportCommands() {
        XCTAssertEqual(MediaKeyCommand(keyCode: 98), .previous)
        XCTAssertEqual(MediaKeyCommand(keyCode: 100), .togglePlayPause)
        XCTAssertEqual(MediaKeyCommand(keyCode: 101), .next)
    }

    func testOtherKeysAreNotMediaCommands() {
        XCTAssertNil(MediaKeyCommand(keyCode: 49))
        XCTAssertNil(MediaKeyCommand(keyCode: 99))
    }
}
