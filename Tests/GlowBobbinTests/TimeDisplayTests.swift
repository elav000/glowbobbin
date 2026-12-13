import XCTest
@testable import GlowBobbin

final class TimeDisplayTests: XCTestCase {
    func testElapsedAndRemainingReadouts() {
        XCTAssertEqual(TimeDisplayMode.elapsed.text(elapsed: 83.8, duration: 240), "1:23")
        XCTAssertEqual(TimeDisplayMode.remaining.text(elapsed: 83.8, duration: 240), "-2:37")
        XCTAssertEqual(TimeDisplayMode.remaining.text(elapsed: 245, duration: 240), "-0:00")
        XCTAssertEqual(TimeDisplayMode.remaining.text(elapsed: 12, duration: 0), "0:12")
    }

    func testTimeDisplayModePersists() {
        let name = "glowbobbin.time-display.tests"
        let suite = UserDefaults(suiteName: name)!
        suite.removePersistentDomain(forName: name)
        TimeDisplayStore.defaults = suite
        defer { TimeDisplayStore.defaults = .standard }
        XCTAssertEqual(TimeDisplayStore.load(), .elapsed)
        TimeDisplayStore.save(.remaining)
        XCTAssertEqual(TimeDisplayStore.load(), .remaining)
    }
}
