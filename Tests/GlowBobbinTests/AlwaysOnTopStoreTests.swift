import XCTest
@testable import GlowBobbin

final class AlwaysOnTopStoreTests: XCTestCase {
    func testPreferenceDefaultsOffAndPersistsBothStates() {
        let previous = AlwaysOnTopStore.defaults
        let suiteName = "glowbobbin-always-on-top-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        AlwaysOnTopStore.defaults = defaults
        defer {
            AlwaysOnTopStore.defaults = previous
            defaults.removePersistentDomain(forName: suiteName)
        }

        XCTAssertFalse(AlwaysOnTopStore.isEnabled)
        AlwaysOnTopStore.isEnabled = true
        XCTAssertTrue(AlwaysOnTopStore.isEnabled)
        AlwaysOnTopStore.isEnabled = false
        XCTAssertFalse(AlwaysOnTopStore.isEnabled)
    }
}
