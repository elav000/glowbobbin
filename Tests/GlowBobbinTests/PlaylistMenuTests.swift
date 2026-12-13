import XCTest
@testable import GlowBobbin

/// Geometry + item mapping for the skinned bottom-bar popup menus.
final class PlaylistMenuGeometryTests: XCTestCase {
    private let metrics = PlaylistMenuMetrics.classic          // 22x18 tiles, 3px bar
    private let bounds = CGRect(x: 0, y: 0, width: 275, height: 232)

    /// Classic ADD button: 22x18 sitting on the bottom bar.
    private let anchor = CGRect(x: 11, y: 194, width: 22, height: 18)

    private func menu(_ itemCount: Int) -> CGRect {
        PlaylistMenuGeometry.menuRect(anchor: anchor, itemCount: itemCount,
                                      metrics: metrics, bounds: bounds)
    }

    func testMenuGrowsUpwardFromTheButton() {
        let r = menu(3)
        XCTAssertEqual(r.maxY, anchor.maxY)          // bottom item sits on the button
        XCTAssertEqual(r.height, 54)                 // 3 * 18, matching the bar sprite
        XCTAssertEqual(r.minY, anchor.maxY - 54)
        XCTAssertEqual(r.minX, anchor.minX)
        XCTAssertEqual(r.width, 22)
    }

    func testRemoveMenuIsTallerToMatchIts72pxBar() {
        XCTAssertEqual(menu(4).height, 72)
    }

    func testBarSitsToTheLeftAndSpansTheMenu() {
        let r = menu(3)
        let bar = PlaylistMenuGeometry.barRect(menu: r, metrics: metrics)
        XCTAssertEqual(bar.maxX, r.minX)
        XCTAssertEqual(bar.width, 3)
        XCTAssertEqual(bar.minY, r.minY)
        XCTAssertEqual(bar.height, r.height)
    }

    func testMenuIsKeptInsideTheWindowOnTheRightEdge() {
        let rightAnchor = CGRect(x: 268, y: 194, width: 22, height: 18)
        let r = PlaylistMenuGeometry.menuRect(anchor: rightAnchor, itemCount: 3,
                                              metrics: metrics, bounds: bounds)
        XCTAssertLessThanOrEqual(r.maxX, bounds.maxX)
    }

    func testMenuLeavesRoomForTheBarOnTheLeftEdge() {
        let leftAnchor = CGRect(x: 0, y: 194, width: 22, height: 18)
        let r = PlaylistMenuGeometry.menuRect(anchor: leftAnchor, itemCount: 3,
                                              metrics: metrics, bounds: bounds)
        let bar = PlaylistMenuGeometry.barRect(menu: r, metrics: metrics)
        XCTAssertGreaterThanOrEqual(bar.minX, bounds.minX)
    }

    func testItemRectsStackTopToBottomWithoutGaps() {
        let r = menu(3)
        let first = PlaylistMenuGeometry.itemRect(0, menu: r, metrics: metrics)
        let second = PlaylistMenuGeometry.itemRect(1, menu: r, metrics: metrics)
        XCTAssertEqual(first.minY, r.minY)
        XCTAssertEqual(second.minY, first.maxY)
        XCTAssertEqual(first.size, CGSize(width: 22, height: 18))
    }

    func testItemIndexHitTesting() {
        let r = menu(3)
        func hit(_ p: CGPoint) -> Int? {
            PlaylistMenuGeometry.itemIndex(at: p, menu: r, metrics: metrics, itemCount: 3)
        }
        XCTAssertEqual(hit(CGPoint(x: r.midX, y: r.minY + 1)), 0)
        XCTAssertEqual(hit(CGPoint(x: r.midX, y: r.minY + 19)), 1)
        XCTAssertEqual(hit(CGPoint(x: r.midX, y: r.maxY - 1)), 2)
        XCTAssertNil(hit(CGPoint(x: r.midX, y: r.minY - 1)))     // above the menu
        XCTAssertNil(hit(CGPoint(x: r.midX, y: r.maxY + 1)))     // below the menu
        XCTAssertNil(hit(CGPoint(x: r.minX - 2, y: r.midY)))     // on the bar, not an item
    }
}

/// The item sets must match the classic sprite sheet: order is the on-screen
/// order Winamp/Webamp use, which differs from the tiles' order in the bitmap.
final class PlaylistMenuModelTests: XCTestCase {
    func testItemOrderMatchesClassicMenus() {
        XCTAssertEqual(PlaylistMenuKind.add.items, [.addURL, .addDir, .addFile])
        XCTAssertEqual(PlaylistMenuKind.rem.items,
                       [.removeMisc, .removeAll, .crop, .removeSelected])
        XCTAssertEqual(PlaylistMenuKind.sel.items,
                       [.invertSelection, .selectZero, .selectAll])
        XCTAssertEqual(PlaylistMenuKind.misc.items, [.sortList, .fileInfo, .miscOptions])
        XCTAssertEqual(PlaylistMenuKind.list.items, [.newList, .saveList, .loadList])
    }

    /// Bar sprites are 54px tall (3 items) except REMOVE at 72px (4 items).
    func testItemCountsMatchTheBarSpriteHeights() {
        for kind in PlaylistMenuKind.allCases {
            let expected: CGFloat = kind == .rem ? 72 : 54
            XCTAssertEqual(CGFloat(kind.items.count) * PlaylistMenuMetrics.classic.itemHeight,
                           expected, "\(kind) menu height")
        }
    }

    func testEveryClusterButtonMapsToAMenu() {
        for button in [PlaylistButton.add, .rem, .sel, .misc, .list] {
            XCTAssertNotNil(PlaylistMenuKind(button: button))
        }
        XCTAssertNil(PlaylistMenuKind(button: .play))   // transport has no menu
    }

    func testEveryActionHasALabelForTheCodedSkin() {
        for kind in PlaylistMenuKind.allCases {
            for action in kind.items {
                XCTAssertFalse(action.label.isEmpty, "\(action) needs a coded-skin label")
            }
        }
    }
}


final class PlaylistCropTests: XCTestCase {
    private func track(_ name: String) -> Track {
        Track(url: URL(fileURLWithPath: "/m/\(name).mp3"), title: name)
    }

    func testCropKeepsOnlyTheSelection() {
        let pl = Playlist()
        pl.replace(with: [track("a"), track("b"), track("c"), track("d")])
        pl.crop(to: IndexSet([1, 3]))
        XCTAssertEqual(pl.tracks.map { $0.displayTitle }, ["b", "d"])
    }

    /// The skinned menus have no disabled state, so CROP with nothing selected
    /// must not wipe the playlist.
    func testCropWithEmptySelectionIsANoOp() {
        let pl = Playlist()
        pl.replace(with: [track("a"), track("b")])
        var fired = 0
        pl.onChange = { fired += 1 }
        pl.crop(to: IndexSet())
        XCTAssertEqual(pl.count, 2)
        XCTAssertEqual(fired, 0)
    }

    func testCropKeepsThePlayingTrackByIdentity() {
        let pl = Playlist()
        let a = track("a"), b = track("b"), c = track("c")
        pl.replace(with: [a, b, c])
        pl.setCurrent(2)
        pl.crop(to: IndexSet([0, 2]))
        XCTAssertTrue(pl.currentTrack === c)
        XCTAssertEqual(pl.currentIndex, 1)
    }
}

/// Classic cluster-button rects are transcribed from Webamp's
/// playlist-window.css. They were 3px left and 10px low, which made the skinned
/// popup menus hang below where Winamp puts them.
final class PlaylistClassicButtonRectTests: XCTestCase {
    private let bar = CGRect(x: 0, y: 200, width: 275, height: 38)

    private func rect(_ b: PlaylistButton) -> CGRect {
        PlaylistBottomBarLayout.rect(for: b, bottomRect: bar, classic: true)!
    }

    func testClusterButtonsMatchWebampOffsets() {
        XCTAssertEqual(rect(.add).minX, 14)
        XCTAssertEqual(rect(.rem).minX, 43)
        XCTAssertEqual(rect(.sel).minX, 72)
        XCTAssertEqual(rect(.misc).minX, 101)
        XCTAssertEqual(rect(.list).minX, bar.maxX - 44)
    }

    /// `bottom: 12px` inside the 38px bar, tiles 22x18.
    func testClusterButtonsSit12pxAboveTheWindowBottom() {
        for button in [PlaylistButton.add, .rem, .sel, .misc, .list] {
            let r = rect(button)
            XCTAssertEqual(bar.maxY - r.maxY, 12, "\(button) bottom inset")
            XCTAssertEqual(r.size, CGSize(width: 22, height: 18), "\(button) size")
        }
    }

    /// The popup hangs off the button, so the button rect being right is what
    /// puts the menu at the correct height.
    func testMenuBottomAlignsWithTheButtonAndClearsTheWindowBottom() {
        let anchor = rect(.sel)
        let menu = PlaylistMenuGeometry.menuRect(anchor: anchor, itemCount: 3,
                                                 metrics: .classic,
                                                 bounds: CGRect(x: 0, y: 0, width: 275, height: 232))
        XCTAssertEqual(menu.maxY, anchor.maxY)
        XCTAssertEqual(bar.maxY - menu.maxY, 12)
    }
}
