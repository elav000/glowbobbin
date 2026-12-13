import XCTest
@testable import GlowBobbin

/// Classic playlist scrollbar: an 8x18 handle on a track spanning the track
/// list, 7px in from the right edge (Webamp PlaylistScrollBar + pledit sprites).
final class PlaylistScrollBarGeometryTests: XCTestCase {
    private let bounds = CGRect(x: 0, y: 0, width: 275, height: 232)

    private var track: CGRect { PlaylistGeometry.scrollBarRect(bounds: bounds) }

    func testScrollBarSitsInTheRightTile() {
        XCTAssertEqual(track.width, 8)
        XCTAssertEqual(bounds.maxX - track.maxX, 7)      // 7px from the edge
        XCTAssertEqual(track.minY, 20)                    // below the title bar
        XCTAssertEqual(track.height, bounds.height - 58)  // 20 title + 38 bottom
    }

    func testScrollBarTracksAResizedWindow() {
        let tall = PlaylistGeometry.scrollBarRect(bounds: CGRect(x: 0, y: 0, width: 400, height: 348))
        XCTAssertEqual(tall.height, 348 - 58)
        XCTAssertEqual(400 - tall.maxX, 7)
    }

    func testHandleAtTopForZeroScroll() {
        let h = PlaylistGeometry.scrollHandleRect(track: track, scrollRow: 0, maxScroll: 10)
        XCTAssertEqual(h.minY, track.minY)
        XCTAssertEqual(h.size, CGSize(width: 8, height: 18))
    }

    func testHandleAtBottomForMaxScroll() {
        let h = PlaylistGeometry.scrollHandleRect(track: track, scrollRow: 10, maxScroll: 10)
        XCTAssertEqual(h.maxY, track.maxY, accuracy: 0.001)
    }

    func testHandleSitsMidwayForHalfScroll() {
        let h = PlaylistGeometry.scrollHandleRect(track: track, scrollRow: 5, maxScroll: 10)
        let expected = track.minY + PlaylistGeometry.handleTravel(track: track) / 2
        XCTAssertEqual(h.minY, expected, accuracy: 0.001)
    }

    func testHandleStaysInsideTheTrackWhenScrollIsOutOfRange() {
        let over = PlaylistGeometry.scrollHandleRect(track: track, scrollRow: 999, maxScroll: 10)
        XCTAssertEqual(over.maxY, track.maxY, accuracy: 0.001)
        let under = PlaylistGeometry.scrollHandleRect(track: track, scrollRow: -5, maxScroll: 10)
        XCTAssertEqual(under.minY, track.minY)
    }

    /// When the whole list fits there is nothing to scroll, so the handle parks
    /// at the top rather than dividing by a zero range.
    func testHandleParksAtTopWhenEverythingFits() {
        let h = PlaylistGeometry.scrollHandleRect(track: track, scrollRow: 0, maxScroll: 0)
        XCTAssertEqual(h.minY, track.minY)
    }

    func testScrollRowFromHandleTopIsTheInverse() {
        for row in stride(from: CGFloat(0), through: 10, by: 2.5) {
            let h = PlaylistGeometry.scrollHandleRect(track: track, scrollRow: row, maxScroll: 10)
            let back = PlaylistGeometry.scrollRow(forHandleTop: h.minY, track: track, maxScroll: 10)
            XCTAssertEqual(back, row, accuracy: 0.001)
        }
    }

    func testScrollRowFromHandleTopClamps() {
        XCTAssertEqual(PlaylistGeometry.scrollRow(forHandleTop: -500, track: track, maxScroll: 10), 0)
        XCTAssertEqual(PlaylistGeometry.scrollRow(forHandleTop: 5000, track: track, maxScroll: 10), 10)
        XCTAssertEqual(PlaylistGeometry.scrollRow(forHandleTop: 100, track: track, maxScroll: 0), 0)
    }

    func testTravelIsNeverNegativeForATinyTrack() {
        let tiny = CGRect(x: 0, y: 0, width: 8, height: 4)
        XCTAssertEqual(PlaylistGeometry.handleTravel(track: tiny), 0)
    }
}
