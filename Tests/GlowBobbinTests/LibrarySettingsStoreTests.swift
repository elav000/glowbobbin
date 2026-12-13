import XCTest
@testable import GlowBobbin

final class LibrarySettingsStoreTests: XCTestCase {
    private var suite: UserDefaults!

    override func setUp() {
        super.setUp()
        suite = UserDefaults(suiteName: "LibrarySettingsStoreTests-\(UUID().uuidString)")
        LibrarySettingsStore.defaults = suite
    }
    override func tearDown() {
        LibrarySettingsStore.defaults = .standard
        super.tearDown()
    }

    func testRoundTripAndDedup() {
        XCTAssertTrue(LibrarySettingsStore.roots().isEmpty)
        let a = URL(fileURLWithPath: "/Volumes/media/music")
        LibrarySettingsStore.addRoot(a)
        LibrarySettingsStore.addRoot(a)                 // duplicate ignored
        XCTAssertEqual(LibrarySettingsStore.roots().map(\.path), [a.path])
        LibrarySettingsStore.removeRoot(a)
        XCTAssertTrue(LibrarySettingsStore.roots().isEmpty)
    }
}
