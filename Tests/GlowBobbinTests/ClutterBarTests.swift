import XCTest
@testable import GlowBobbin

final class ClutterBarTests: XCTestCase {
    func testClassicButtonLocationsMapToFiveDistinctControls() {
        let buttons = ClutterButton.allCases
        XCTAssertEqual(buttons.count, 5)
        for button in buttons {
            let rect = Layout.clutterButton(button)
            XCTAssertTrue(Layout.clutterBar.contains(rect))
            XCTAssertEqual(Layout.clutterButton(at: CGPoint(x: rect.midX, y: rect.midY)), button)
        }
        XCTAssertNil(Layout.clutterButton(at: CGPoint(x: 24, y: 33)))
        XCTAssertNil(Layout.clutterButton(at: CGPoint(x: 14, y: 23)))
    }
}
