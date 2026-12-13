import AppKit
import XCTest
@testable import GlowBobbin

final class DoubleSizeTests: XCTestCase {
    func testPreferenceDefaultsOffAndPersists() {
        let previous = DoubleSizeStore.defaults
        let name = "glowbobbin-double-size-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        DoubleSizeStore.defaults = defaults
        defer {
            DoubleSizeStore.defaults = previous
            defaults.removePersistentDomain(forName: name)
        }
        XCTAssertFalse(DoubleSizeStore.isEnabled)
        DoubleSizeStore.isEnabled = true
        XCTAssertTrue(DoubleSizeStore.isEnabled)
        DoubleSizeStore.isEnabled = false
        XCTAssertFalse(DoubleSizeStore.isEnabled)
    }

    func testSkinWindowScalesLogicalCoordinatesAndKeepsTopLeftOnResize() {
        let logical = CGSize(width: 275, height: 116)
        let window = SkinWindow(size: logical, displayScale: 2)
        let view = NSView(frame: NSRect(origin: .zero, size: window.frame.size))
        window.contentView = view
        view.setBoundsSize(logical)
        XCTAssertEqual(window.frame.size, CGSize(width: 550, height: 232))
        XCTAssertEqual(view.bounds.size, logical)
        XCTAssertEqual(view.convert(CGPoint(x: 10, y: 10), to: nil).x, 20, accuracy: 0.001)
        XCTAssertEqual(view.convert(CGPoint(x: 20, y: 20), from: nil).x, 10, accuracy: 0.001)

        let top = window.frame.maxY
        window.displayScale = 1
        window.setLogicalSize(logical)
        XCTAssertEqual(window.frame.size, logical)
        XCTAssertEqual(window.frame.maxY, top, accuracy: 0.001)
        XCTAssertEqual(view.bounds.size, logical)
        XCTAssertEqual(view.convert(CGPoint(x: 10, y: 10), to: nil).x, 10, accuracy: 0.001)
    }

    func testPlaylistResizeGridDoublesPhysicalStepButRetainsLogicalSize() {
        let size = PlaylistGeometry.snappedPhysicalSize(width: 600, height: 522, scale: 2)
        XCTAssertEqual(size, CGSize(width: 600, height: 522))
        XCTAssertEqual(PlaylistGeometry.snappedPhysicalSize(width: 625, height: 551, scale: 2),
                       CGSize(width: 650, height: 580))
    }
}
